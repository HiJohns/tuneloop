// Content rendering helpers shared by H5 and weapp (single source).
// Extracted from ContentPage.jsx (#1830) so the membership handbook can
// reuse the same URL normalization for rich-text rendering.

// Normalize relative src/href URLs in rich-text HTML to absolute ones.
// WeChat mini-program <rich-text> does not resolve relative image URLs —
// they must be full https URLs. `origin` is derived from the API base
// (env.apiBaseUrl minus the /api suffix) so assets resolve to the current
// environment (wx / prewx).
export const normalizeContentUrls = (html, origin) => {
  if (!html || !origin) return html
  return html.replace(/(src|href)=(["'])\/(?!\/)/g, `$1=$2${origin}/`)
}

// Inject inline max-width on every <img> in rich-text HTML.
// WeChat native <rich-text> renders its internal nodes in a WebView that is
// isolated from page/body CSS, so the global app.css `img{max-width:100%}`
// (which only takes effect on H5) cannot constrain weapp images. Inline style
// is the only reliable way to make oversized images fit the screen width.
export const injectResponsiveImageStyle = (html) => {
  if (!html) return html
  return html.replace(/<img(?![^>]*\bstyle=)/gi, '<img style="max-width:100%;height:auto;"')
}

// Split quill-editor standalone image blocks (<p ...><img ...></p>) out of
// rich-text HTML so each image can be rendered as a Taro <Image> component.
// This is required because weapp <rich-text> cannot attach tap handlers to
// its internal nodes, making it impossible to preview the reduced images.
// Returns an ordered array: [{type:'html',content}, {type:'img',src}, ...].
// Non-image segments are preserved verbatim; when no image exists a single
// html segment is returned.
const extractImgSrc = (tag) => {
  const match = tag.match(/\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>]+))/i)
  if (!match) return ''
  return match[1] ?? match[2] ?? match[3] ?? ''
}

const isEmptyParaWrapper = (fragment) => {
  if (!fragment) return true
  const stripped = fragment.replace(/<\/?p\b[^>]*>/gi, '').trim()
  return stripped === ''
}

export const splitRichTextImages = (html) => {
  if (!html) return [{ type: 'html', content: html || '' }]
  const hasImage = /<img[\s>]/i.test(html)
  if (!hasImage) return [{ type: 'html', content: html }]

  const segments = []
  let buffer = ''
  const openParas = []

  const flush = () => {
    if (isEmptyParaWrapper(buffer)) {
      buffer = ''
      return
    }
    segments.push({ type: 'html', content: buffer })
    buffer = ''
  }

  const tagRe = /<[^>]*>/g
  let lastIndex = 0
  let match
  while ((match = tagRe.exec(html)) !== null) {
    if (match.index > lastIndex) {
      buffer += html.slice(lastIndex, match.index)
    }
    const tag = match[0]
    lastIndex = tagRe.lastIndex
    const nameMatch = tag.match(/^<\s*(\/?)\s*([a-zA-Z][a-zA-Z0-9]*)/)
    const closing = nameMatch ? nameMatch[1] === '/' : false
    const name = nameMatch ? nameMatch[2].toLowerCase() : ''

    if (name === 'p' && !closing) {
      buffer += tag
      if (!/\/\s*>$/.test(tag)) openParas.push(tag)
      continue
    }
    if (name === 'p' && closing) {
      if (openParas.length > 0) openParas.pop()
      buffer += tag
      continue
    }
    if (name === 'img' && !closing) {
      const src = extractImgSrc(tag)
      if (!src) {
        buffer += tag
        continue
      }
      if (openParas.length > 0) {
        const openTag = openParas.pop()
        buffer += '</p>'
        flush()
        segments.push({ type: 'img', src })
        buffer = openTag
        openParas.push(openTag)
      } else {
        flush()
        segments.push({ type: 'img', src })
      }
      continue
    }
    buffer += tag
  }
  if (lastIndex < html.length) buffer += html.slice(lastIndex)
  flush()

  return segments.length > 0 ? segments : [{ type: 'html', content: html }]
}

// #2049 富文本 → 纯文本摘要（列表卡片用）：去标签 + 解实体 + 折叠空白。
export const htmlToPlainText = (html) => {
  if (!html) return ''
  return String(html)
    .replace(/<[^>]*>/g, ' ')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/\s+/g, ' ')
    .trim()
}

// #3227 列表摘要：富文本 → 纯文本，再按「句末标点」截断到 <= maxChars 的最后一个
// 完整句子；无句末标点则退到词边界，最后才硬截断；任何裁剪都以 '…' 收尾。
// 列表卡片只允许引用本 helper（禁止在页面内复制截断实现）。
const SENTENCE_ENDS = '。！？；!?;'

export const summarizePlainText = (html, maxChars = 56) => {
  const plain = htmlToPlainText(html)
  if (!plain) return ''
  // fail-open：非法上限不得把可见文本静默截成空串（用户可见信息丢失）。
  if (!Number.isFinite(maxChars) || maxChars <= 0) return plain
  if (plain.length <= maxChars) return plain

  const head = plain.slice(0, maxChars)
  const floor = Math.ceil(maxChars / 2)
  let cut = -1
  for (let i = head.length - 1; i >= 0; i -= 1) {
    if (SENTENCE_ENDS.includes(head[i])) { cut = i; break }
  }
  if (cut >= floor) return `${plain.slice(0, cut + 1)}…`

  // 句末标点太靠前（会丢掉一半以上信息）→ 退到空白词边界。
  const sp = head.lastIndexOf(' ')
  if (sp >= floor) return `${plain.slice(0, sp).trimEnd()}…`

  // 最后才硬截断，且不得切在拉丁单词中间。
  const isWord = (c) => /[A-Za-z0-9]/.test(c || '')
  let end = maxChars
  while (end > 1 && isWord(plain[end - 1]) && isWord(plain[end])) end -= 1
  if (end <= 1 && isWord(plain[0])) end = maxChars
  return `${plain.slice(0, end)}…`
}
