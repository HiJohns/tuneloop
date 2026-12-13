// #3389: H5 "path parameter" legacy links -> the single canonical query form
// (#1674: navigation is always query-based). This only adds read-compatibility for
// old bookmarks/external links; it never introduces new path-parameter navigation,
// and the shared page .jsx never imports useParams (weapp has no path params).
import { Navigate, useParams } from 'react-router-dom'

export default function PathParamRedirect({ to, pathParam = 'id', queryParam = 'id' }) {
  const params = useParams() || {}
  const raw = params[pathParam]
  const value = typeof raw === 'string' ? raw.trim() : ''
  if (!value) return <Navigate to={to} replace />
  return <Navigate to={`${to}?${queryParam}=${encodeURIComponent(value)}`} replace />
}
