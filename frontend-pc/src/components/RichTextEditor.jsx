import { forwardRef, useImperativeHandle, useMemo, useRef, useState } from 'react'
import { message } from 'antd'
import ReactQuill from 'react-quill'
import 'react-quill/dist/quill.snow.css'
import { api } from '../services/api'
import { createRichTextModules } from '../utils/richTextEditor'

// Shared PC rich text editor component (#3733). The only place that imports
// react-quill for editors that support image upload.
const RichTextEditor = forwardRef(function RichTextEditor(
  { defaultValue = '', onChange, placeholder, height = 300, style, className },
  ref,
) {
  const quillRef = useRef(null)
  // #3780: local upload state drives the blocking overlay; keeping it local
  // means parent pages do not re-render while an image is uploading.
  const [uploading, setUploading] = useState(false)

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

  return (
    <div style={{ position: 'relative' }}>
      <ReactQuill
        ref={quillRef}
        theme="snow"
        defaultValue={defaultValue}
        onChange={onChange}
        placeholder={placeholder}
        className={className}
        style={{ marginBottom: 12, height, ...style }}
        modules={modules}
      />
      {uploading && (
        <div
          data-testid="rich-text-upload-overlay"
          style={{
            position: 'absolute',
            inset: 0,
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
