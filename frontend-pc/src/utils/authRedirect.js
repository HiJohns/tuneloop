// #3782: single source of truth for the post-OAuth redirect target on PC.
// Saves the current relative location before a forced re-login and consumes it
// once after the OAuth callback succeeds.

export const POST_AUTH_REDIRECT_KEY = 'post_auth_redirect'

function defaultStorage() {
  try {
    return typeof sessionStorage !== 'undefined' ? sessionStorage : null
  } catch (e) {
    return null
  }
}

function hasControlChar(value) {
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i)
    if (code <= 0x1f || code === 0x7f) return true
  }
  return false
}

export function sanitizePostAuthRedirect(raw) {
  if (typeof raw !== 'string' || raw === '') return '/'
  if (!raw.startsWith('/')) return '/'
  if (raw.startsWith('//')) return '/'
  if (raw.startsWith('/\\')) return '/'
  if (raw.includes('\\')) return '/'
  if (hasControlChar(raw)) return '/'
  const pathPart = raw.split(/[?#]/)[0]
  if (pathPart === '/callback' || pathPart === '/logout') return '/'
  return raw
}

export function savePostAuthRedirect(locationLike, storage) {
  const store = storage !== undefined ? storage : defaultStorage()
  if (!store) return false
  const pathname = (locationLike && locationLike.pathname) || ''
  const search = (locationLike && locationLike.search) || ''
  if (!pathname || !pathname.startsWith('/')) return false
  if (pathname === '/callback' || pathname === '/logout') return false
  if (pathname === '/') {
    store.removeItem(POST_AUTH_REDIRECT_KEY)
    return false
  }
  const target = sanitizePostAuthRedirect(pathname + search)
  if (target === '/') return false
  store.setItem(POST_AUTH_REDIRECT_KEY, target)
  return true
}

export function saveCurrentPostAuthRedirect(storage) {
  if (typeof window === 'undefined' || !window.location) return false
  return savePostAuthRedirect(window.location, storage)
}

export function consumePostAuthRedirect(storage) {
  const store = storage !== undefined ? storage : defaultStorage()
  if (!store) return '/'
  const raw = store.getItem(POST_AUTH_REDIRECT_KEY)
  store.removeItem(POST_AUTH_REDIRECT_KEY)
  return sanitizePostAuthRedirect(raw)
}

export function clearPostAuthRedirect(storage) {
  const store = storage !== undefined ? storage : defaultStorage()
  if (!store) return
  store.removeItem(POST_AUTH_REDIRECT_KEY)
}
