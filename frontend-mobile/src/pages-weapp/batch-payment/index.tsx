import { useIdentityGuard } from '../../hooks/useIdentityGuard'
import BatchPayment from '../../pages/BatchPayment'
import PageShell from '../../components/PageShell'

export default function BatchPaymentWithGuard() {
  useIdentityGuard()
  return <PageShell><BatchPayment /></PageShell>
}
