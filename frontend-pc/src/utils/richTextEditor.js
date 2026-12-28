// Shared PC rich text editor helpers (#3733).
// Single source of truth for the toolbar configuration and the image upload /
// cursor insertion handler used by every PC editor that supports images.

export const RICH_TEXT_TOOLBAR_CONTAINER = [
  [{ header: [1, 2, 3, false] }],
  ['bold', 'italic', 'underline', 'strike'],
  [{ list: 'ordered' }, { list: 'bullet' }],
  [{ align: [] }],
  ['link', 'image'],
  ['clean'],
]

// captureSelection records the editor selection at toolbar-click time (#3780).
// The upload is asynchronous; reading getSelection(true) after it finishes
// would focus and fall back to Quill's savedRange (Range(0,0)) and insert the
// image at the very beginning instead of the user's cursor.
export function captureSelection(quill) {
  if (!quill || typeof quill.getSelection !== 'function') return null
  const range = quill.getSelection()
  if (range && Number.isInteger(range.index) && range.index >= 0) {
    return { index: range.index, length: range.length || 0 }
  }
  return null
}

export function insertImageAtCursor(quill, url, savedRange = null) {
  if (!quill) return false
  let index
  if (savedRange && Number.isInteger(savedRange.index) && savedRange.index >= 0) {
    index = savedRange.index
  } else {
    const range = quill.getSelection(true)
    index = range?.index != null ? range.index : quill.getLength()
  }
  quill.insertEmbed(index, 'image', url)
  quill.setSelection(index + 1)
  return true
}

function defaultCreateFileInput() {
  const input = document.createElement('input')
  input.type = 'file'
  input.accept = 'image/*'
  return input
}

// Returns a Quill toolbar handler that ignores every argument passed by Quill
// (toolbar handlers receive the button value as first arg) and resolves the
// current editor only through the closed-over getQuill() of its own instance.
export function createImageHandler({
  getQuill,
  uploadFile,
  notifyError,
  createFileInput = defaultCreateFileInput,
  onUploadStateChange,
} = {}) {
  let uploading = false
  return async () => {
    if (uploading) return
    // Capture the selection synchronously while the toolbar click is still the
    // active interaction, before the file picker steals focus (#3780 D1).
    const savedRange = captureSelection(getQuill?.())
    const input = createFileInput()
    input.onchange = async () => {
      const file = input.files?.[0]
      if (!file) return
      if (uploading) return
      uploading = true
      onUploadStateChange?.(true)
      try {
        const res = await uploadFile(file)
        if (res && res.code === 20000 && res.data?.url) {
          const quill = getQuill?.()
          if (!quill) {
            notifyError('图片上传失败')
          } else {
            insertImageAtCursor(quill, res.data.url, savedRange)
          }
        } else {
          notifyError((res && res.message) || '图片上传失败')
        }
      } catch {
        notifyError('图片上传失败')
      } finally {
        uploading = false
        onUploadStateChange?.(false)
      }
    }
    input.click()
  }
}

export function createRichTextModules(deps) {
  return {
    toolbar: {
      container: RICH_TEXT_TOOLBAR_CONTAINER,
      handlers: {
        image: createImageHandler(deps),
      },
    },
  }
}
