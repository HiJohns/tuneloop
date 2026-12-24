import { forwardRef, useImperativeHandle, useMemo, useRef } from 'react'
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
  }), [])

  return (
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
  )
})

export default RichTextEditor
