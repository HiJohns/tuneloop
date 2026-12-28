import { useIdentityGuard } from '../../hooks/useIdentityGuard'
import MembershipHandbook from '../../pages/MembershipHandbook'
import PageShell from '../../components/PageShell'

export default function MembershipHandbookWithGuard() {
  useIdentityGuard()
  return <PageShell><MembershipHandbook /></PageShell>
}
