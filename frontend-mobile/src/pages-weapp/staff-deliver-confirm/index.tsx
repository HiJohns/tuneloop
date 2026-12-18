import { useIdentityGuard } from '../../hooks/useIdentityGuard'
import StaffDeliverConfirm from '../../pages/StaffDeliverConfirm'
import PageShell from '../../components/PageShell'
export default function StaffDeliverConfirmWithGuard() {
  useIdentityGuard()
  return <PageShell><StaffDeliverConfirm /></PageShell>
}
