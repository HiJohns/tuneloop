// #3700: runtime bottom safe-area helpers shared by weapp/H5.
// The platform exposes window/safeArea info; these pure helpers turn it into
// layout values without hardcoding any device pixel height.

export const SAFE_BOTTOM_VAR = 'var(--safe-area-bottom, env(safe-area-inset-bottom, 0px))'

function finiteNumber(value) {
  const n = Number(value)
  return Number.isFinite(n) ? n : null
}

export function computeBottomSafeInset(info = {}) {
  if (!info || typeof info !== 'object') return 0
  const insets = info.safeAreaInsets
  const insetBottom = insets && typeof insets === 'object' ? finiteNumber(insets.bottom) : null
  const screenHeight = finiteNumber(info.screenHeight)
  const windowHeight = finiteNumber(info.windowHeight)
  const referenceHeight = screenHeight != null && screenHeight > 0
    ? screenHeight
    : (windowHeight != null && windowHeight > 0 ? windowHeight : null)

  let raw = null
  if (insetBottom != null && insetBottom >= 0) {
    raw = insetBottom
  } else if (info.safeArea && typeof info.safeArea === 'object') {
    const safeBottom = finiteNumber(info.safeArea.bottom)
    if (safeBottom != null) {
      if (screenHeight != null && screenHeight > 0) raw = screenHeight - safeBottom
      else if (windowHeight != null && windowHeight > 0) raw = windowHeight - safeBottom
    }
  }

  if (raw == null || !Number.isFinite(raw) || raw < 0) return 0
  // Guard against impossible API values (e.g. > half the screen would create
  // a huge blank area); treat as missing instead of trusting it.
  if (referenceHeight != null && referenceHeight > 0 && raw > referenceHeight * 0.5) return 0
  return Math.round(raw)
}

export function safeBottomPadding(basePx) {
  const n = Number(basePx)
  const base = Number.isFinite(n) && n >= 0 ? n : 0
  return `calc(${base}px + ${SAFE_BOTTOM_VAR})`
}
