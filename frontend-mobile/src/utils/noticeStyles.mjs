// #3081：下单页辅助文案统一样式——协议提示（legal）与物流费警示（warning）共用
// 字号/字重/行高/颜色，仅对齐与外边距按语义保留差异。
// 约束：必须内联使用（weapp 会删除含 `[` 的任意值 Tailwind 类）；
//      lineHeight 必须是字符串像素值（数字在 React/Taro 中表示倍数）。
export const NOTICE_BASE = Object.freeze({
  fontSize: 13,
  fontWeight: 500,
  lineHeight: '20px',
  color: '#C21838',
})

export const NOTICE_LEGAL = Object.freeze({
  ...NOTICE_BASE, display: 'block', textAlign: 'center', marginBottom: 8,
})

export const NOTICE_WARNING = Object.freeze({
  ...NOTICE_BASE, display: 'block', textAlign: 'left', marginTop: 8,
})
