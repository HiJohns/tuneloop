// #3389: H5 "path parameter" legacy links -> the single canonical query form
// (#1674: navigation is always query-based). This only adds read-compatibility for
// old bookmarks/external links; it never introduces new path-parameter navigation,
// and the shared page .jsx never imports useParams (weapp has no path params).
//
// #3390: the legacy path form also carried an extra query string (e.g.
// `/receive/<id>?instrument=<id>`, and `post_auth_redirect` keeps `location.search`
// across login). The target page reads those extra params (instrument/resume_pending/
// consent), so the redirect must merge them instead of overwriting the whole search.
import { Navigate, useLocation, useParams } from 'react-router-dom'

export default function PathParamRedirect({ to, pathParam = 'id', queryParam = 'id' }) {
  const params = useParams() || {}
  const location = useLocation() || {}
  const raw = params[pathParam]
  const value = typeof raw === 'string' ? raw.trim() : ''
  if (!value) return <Navigate to={to} replace />
  const merged = new URLSearchParams(location.search || '')
  merged.set(queryParam, value)
  return <Navigate to={`${to}?${merged.toString()}`} replace />
}
