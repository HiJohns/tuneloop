import { useIdentityGuard } from '../../hooks/useIdentityGuard'
import AccountCancel from '../../pages/AccountCancel'
import PageShell from '../../components/PageShell'
export default function AccountCancelWithGuard() {
  useIdentityGuard()
  return <PageShell><AccountCancel /></PageShell>
}
