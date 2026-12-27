// #3571: fetch the authoritative business role from GET /api/users/me.
// Fail-closed: network errors / non-20000 responses / missing field are treated
// as non-manager. Never cached in storage/localStorage (account switch must not
// leak a previous admin role).
import { useEffect, useState } from 'react'
import { apiFetch } from '../services/api'
import { env } from '../platform'
import { normalizeBusinessRole, isInventoryManagerRole } from '../utils/businessRole'

export function useInventoryManagerRole() {
  const [role, setRole] = useState(null)
  const [loading, setLoading] = useState(true)

  useEffect(() => {
    let active = true
    const loadRole = async () => {
      try {
        const resp = await apiFetch(`${env.apiBaseUrl}/users/me`)
        const result = await resp.json()
        if (!active) return
        if (result?.code === 20000) {
          setRole(normalizeBusinessRole(result.data?.business_role))
        } else {
          setRole('')
        }
      } catch {
        if (active) setRole('')
      } finally {
        if (active) setLoading(false)
      }
    }
    loadRole()
    return () => { active = false }
  }, [])

  return {
    role,
    loading,
    isInventoryManager: !loading && isInventoryManagerRole(role),
  }
}
