import { useIdentityGuard } from '../../hooks/useIdentityGuard'
import AgreementSign from '../../pages/AgreementSign'
import PageShell from '../../components/PageShell'
export default function AgreementSignWithGuard() {
  useIdentityGuard()
  return <PageShell><AgreementSign /></PageShell>
}
