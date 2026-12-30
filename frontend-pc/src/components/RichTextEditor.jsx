import { forwardRef, useEffect, useImperativeHandle, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { message } from 'antd'
import ReactQuill from 'react-quill'
import 'react-quill/dist/quill.snow.css'
import { api } from '../services/api'
import { computeOverlayBounds, createRichTextModules } from '../utils/richTextEditor'

// Shared PC rich text editor component (#3733). The only place that imports
// react-quill for editors that support image upload.
const RichTextEditor = forwardRef(function RichTextEditor(
  { defaultValue = '', onChange, placeholder, height = 300, style, className },
  ref,
) {
  const quillRef = useRef(null)
  const containerRef = useRef(null)
  // #3780: local upload state drives the blocking overlay; keeping it local
  // means parent pages do not re-render while an image is uploading.
  const [uploading, setUploading] = useState(false)
  // #3818: overlay bounds are measured from the rendered container/editor/
  // toolbar union so the overlay covers overflowing rows (e.g. the last line).
  const [overlayBounds, setOverlayBounds] = useState(null)

  useImperativeHandle(ref, () => ({
    getEditor: () => quillRef.current?.getEditor?.(),
  }), [])

  // #1927: empty deps keep the modules reference stable for this instance so a
  // parent re-render (e.g. saving state) never triggers react-quill@2.0.0
  // regenerate / blank editor.
  const modules = useMemo(() => createRichTextModules({
    getQuill: () => quillRef.current?.getEditor?.(),
    uploadFile: (file) => {
      const formData = new FormData()
      formData.append('file', file)
      return api.uploadFile('/upload', formData)
    },
    notifyError: (msg) => message.error(msg),
    onUploadStateChange: (value) => setUploading(Boolean(value)),
  }), [])

  useLayoutEffect(() => {
    if (!uploading) {
      setOverlayBounds(null)
      return undefined
    }
    const container = containerRef.current
    if (!container) return undefined
    const measure = () => {
      const node = containerRef.current
      if (!node) return
      const containerRect = node.getBoundingClientRect()
      const editorDom = node.querySelector('.ql-editor')
      const toolbarDom = node.querySelector('.ql-toolbar')
      const editorRect = editorDom ? editorDom.getBoundingClientRect() : containerRect
      const toolbarRect = toolbarDom ? toolbarDom.getBoundingClientRect() : null
      setOverlayBounds(computeOverlayBounds(containerRect, editorRect, toolbarRect))
    }
    measure()
    window.addEventListener('resize', measure)
    let observer = null
    if (typeof ResizeObserver !== 'undefined') {
      observer = new ResizeObserver(measure)
      observer.observe(container)
      const editorDom = container.querySelector('.ql-editor')
      if (editorDom) observer.observe(editorDom)
    }
    return () => {
      window.removeEventListener('resize', measure)
      if (observer) observer.disconnect()
    }
  }, [uploading])

  useEffect(() => {
    if (!uploading) return undefined
    const container = containerRef.current
    const activeEl = typeof document !== 'undefined' ? document.activeElement : null
    if (container && activeEl && container.contains(activeEl) && typeof activeEl.blur === 'function') {
      activeEl.blur()
    }
    const quill = quillRef.current?.getEditor?.()
    const wasEnabled = quill ? !quill.container?.classList?.contains('ql-disabled') : false
    if (quill && wasEnabled) quill.enable(false)
    return () => {
      if (quill && wasEnabled && quill.container?.isConnected) quill.enable(true)
    }
  }, [uploading])

  const blockWhileUploading = (event) => {
    if (!uploading) return
    event.preventDefault()
    event.stopPropagation()
  }

  const overlayPositionStyle = overlayBounds
    ? {
        top: overlayBounds.top,
        left: overlayBounds.left,
        width: overlayBounds.width,
        height: overlayBounds.height,
      }
    : { inset: 0 }

  return (
    <div
      ref={containerRef}
      className="rich-text-editor"
      style={{
        position: 'relative',
        marginBottom: 12,
        '--rich-text-editor-height': `${height}px`,
      }}
      onKeyDownCapture={blockWhileUploading}
      onKeyPressCapture={blockWhileUploading}
      onBeforeInputCapture={blockWhileUploading}
      onPasteCapture={blockWhileUploading}
      onDropCapture={blockWhileUploading}
      onMouseDownCapture={blockWhileUploading}
    >
      <ReactQuill
        ref={quillRef}
        theme="snow"
        defaultValue={defaultValue}
        onChange={onChange}
        placeholder={placeholder}
        className={className}
        style={style}
        modules={modules}
      />
      {uploading && (
        <div
          data-testid="rich-text-upload-overlay"
          style={{
            position: 'absolute',
            ...overlayPositionStyle,
            zIndex: 10,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            background: 'rgba(255, 255, 255, 0.72)',
            color: '#666',
            fontSize: 14,
            pointerEvents: 'auto',
            cursor: 'wait',
          }}
        >
          上传中...
        </div>
      )}
    </div>
  )
})

export default RichTextEditor
