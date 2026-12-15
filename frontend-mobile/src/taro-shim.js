import React, { forwardRef, useRef } from 'react'
import { shouldLoadMore } from './utils/scrollLayout'

export const View = 'div'
export const Text = 'span'
export const Image = 'img'
export const Button = 'button'
// #3372: H5 的 ScrollView 不能是字符串 'div' —— Taro 的触底事件 onScrollToLower
// 不是 React 的已知事件，字符串映射下 React 不会挂监听，4 个列表页的「触底加载
// 下一页」在 H5 上 0 触发。这里用 forwardRef 组件在 H5 复刻 weapp 原生语义：
//   * onScroll + 距底 <= lowerThreshold（默认 50px，与 weapp bindscrolltolower 同名同义）
//   * 同位置只回调一次（H5 scroll 事件 ~60Hz，页面守卫是异步 state，不去重会连跳两页）
//   * 不可测量（scrollHeight <= 0）不回调
// weapp 构建不经过本 shim（config/index.js 不 alias @tarojs/components），行为不变。
export const DEFAULT_LOWER_THRESHOLD = 50

// Taro 专有 props：字符串映射时代会被 React 原样透传到 DOM（scrolly=... + 警告），
// 组件化后必须显式剥离；不参与任何视觉/交互。
const TARO_ONLY_SCROLL_PROPS = [
  'scrollX', 'scrollY', 'scrollTop', 'scrollLeft', 'scrollWithAnimation', 'scrollIntoView',
  'enhanced', 'showScrollbar', 'enableBackToTop', 'enableFlex', 'pagingEnabled',
  'fastDeceleration', 'bounces', 'usingSticky', 'refresherEnabled', 'refresherThreshold',
  'refresherDefaultStyle', 'refresherBackground', 'lowerThreshold', 'upperThreshold',
  'onScrollToLower', 'onScrollToUpper', 'onDragStart', 'onDragEnd',
]

const toNumber = (value) => {
  const n = Number(value)
  return Number.isFinite(n) ? n : 0
}

const normalizeThreshold = (value) => {
  const n = Number(value)
  return Number.isFinite(n) && n >= 0 ? n : DEFAULT_LOWER_THRESHOLD
}

export const ScrollView = forwardRef((props, ref) => {
  const {
    onScroll,
    onScrollToLower,
    lowerThreshold,
    scrollX,
    scrollY,
    children,
    ...rest
  } = props
  // 上次命中触底的三元组：同位置重复 scroll 事件不重复回调（新位置/新高度自然重新武装）。
  const lastLowerKeyRef = useRef(null)

  const domProps = { ...rest }
  TARO_ONLY_SCROLL_PROPS.forEach((key) => { delete domProps[key] })
  if (scrollY) domProps['data-scroll-y'] = '1'
  if (scrollX) domProps['data-scroll-x'] = '1'

  // #3381:HORIZONTAL_OVERFLOW_CONTRACT:BEGIN
  // scrollX 在 H5 的 div 上不是已知属性：容器必须自带横向 overflow 契约，否则
  // flex + whitespace-nowrap 的内容溢出 overflow:visible 的容器，既撑宽整页
  // （documentElement.scrollWidth > 视口）又无法横滑（MyLeases 子筛选条）。
  // 只对 scrollX 生效；scrollY 分支保持中性（纵向 overflow 归 #3370 逐页收口）。
  // 契约在前、调用方 style 在后：页面显式值仍是最终值（不破坏既有覆盖语义）。
  if (scrollX) {
    domProps.style = {
      overflowX: 'auto',
      overflowY: 'hidden',
      WebkitOverflowScrolling: 'touch',
      maxWidth: '100%',
      ...(domProps.style || {}),
    }
  }
  // #3381:HORIZONTAL_OVERFLOW_CONTRACT:END

  if (typeof onScroll === 'function' || typeof onScrollToLower === 'function') {
    domProps.onScroll = (event) => {
      if (typeof onScroll === 'function') onScroll(event)
      if (typeof onScrollToLower !== 'function') return
      const target = (event && (event.currentTarget || event.target)) || null
      if (!target) return
      const scrollTop = toNumber(target.scrollTop)
      const scrollHeight = toNumber(target.scrollHeight)
      const viewportHeight = toNumber(target.clientHeight)
      const hit = shouldLoadMore({
        scrollTop,
        viewportHeight,
        scrollHeight,
        threshold: normalizeThreshold(lowerThreshold),
      })
      if (!hit) {
        lastLowerKeyRef.current = null
        return
      }
      const key = `${scrollTop}:${scrollHeight}:${viewportHeight}`
      if (lastLowerKeyRef.current === key) return
      lastLowerKeyRef.current = key
      onScrollToLower(event)
    }
  }

  return React.createElement('div', { ...domProps, ref }, children)
})
export const Swiper = 'div'
export const SwiperItem = 'div'
export const Video = 'video'
export const Camera = 'div'
// #3528: Taro 的 `<Input password>` 是布尔 prop；H5 字符串映射下它只会被透传成
// 普通 DOM 属性，浏览器仍按文本框渲染。组件化后剥离该 Taro 专有属性，并在
// password 为真时映射为 DOM `type="password"`（优先于显式 type）；其余 props
// （className/style/onChange/placeholder/value/type 等）与 ref 原样保留。
export const Input = forwardRef((props, ref) => {
  const { password, ...rest } = props
  const domProps = { ...rest }
  if (password) domProps.type = 'password'
  return React.createElement('input', { ...domProps, ref })
})
export const Radio = 'input'
export const Switch = 'input'
export const Slider = 'input'
export const Textarea = 'textarea'
export const Loading = 'div'
export const Block = 'div'
export const CoverView = 'div'
export const CoverImage = 'img'
export const MovableView = 'div'
export const MoveableArea = 'div'
export const Map = 'div'
export const Canvas = 'canvas'
export const Picker = 'select'
export const Label = 'label'
export const RichText = ({ nodes, className, style }) => React.createElement('div', {
  className,
  style,
  dangerouslySetInnerHTML: { __html: typeof nodes === 'string' ? nodes : (Array.isArray(nodes) ? nodes.map(n => n.children || n).join('') : '') }
})
