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

export function insertImageAtCursor(quill, url) {
  if (!quill) return false
  const range = quill.getSelection(true)
  const index = range?.index != null ? range.index : quill.getLength()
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
} = {}) {
  return async () => {
    const input = createFileInput()
    input.onchange = async () => {
      const file = input.files?.[0]
      if (!file) return
      try {
        const res = await uploadFile(file)
        if (res && res.code === 20000 && res.data?.url) {
          const quill = getQuill?.()
          if (!quill) {
            notifyError('图片上传失败')
            return
          }
          insertImageAtCursor(quill, res.data.url)
        } else {
          notifyError((res && res.message) || '图片上传失败')
        }
      } catch {
        notifyError('图片上传失败')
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
