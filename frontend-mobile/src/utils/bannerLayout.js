// #3874: single source of truth for weapp home banner aspect-ratio fallback
// and layout math. Missing / invalid ratios (0, negative, NaN, null, undefined)
// must never enter the heightFix full-screen branch.

export const DEFAULT_BANNER_ASPECT_RATIO = 750 / 456

export function normalizeBannerAspectRatio(value) {
  const n = Number(value)
  if (!Number.isFinite(n) || n <= 0) return DEFAULT_BANNER_ASPECT_RATIO
  return n
}

export function resolveBannerImageMode({ aspectRatio, screenWidth, screenHeight } = {}) {
  const ratio = normalizeBannerAspectRatio(aspectRatio)
  const sw = Number(screenWidth)
  const sh = Number(screenHeight)
  const validScreen = Number.isFinite(sw) && Number.isFinite(sh) && sw > 0 && sh > 0
  // Invalid screen metrics stay conservative: render as a wide banner
  // (widthFix) instead of risking a full-screen heightFix stretch.
  const isWide = validScreen ? ratio >= sw / sh : true
  return { ratio, isWide, mode: isWide ? 'widthFix' : 'heightFix' }
}

export function computeBannerBottom({ aspectRatio, windowWidth, viewportHeight, fallbackBottom } = {}) {
  const ratio = normalizeBannerAspectRatio(aspectRatio)
  const bw = Number(windowWidth)
  const bh = Number(viewportHeight)
  if (!Number.isFinite(bw) || !Number.isFinite(bh) || bw <= 0 || bh <= 0) {
    return fallbackBottom
  }
  const isWide = ratio >= bw / bh
  if (isWide) return bw / ratio
  return Math.min(bh, fallbackBottom)
}
