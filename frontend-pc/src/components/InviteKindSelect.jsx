// #3276：邀请身份下拉的共享控件（唯一实现，S2）。
//
// 三处邀请发送点（直属成员管理弹窗、人员管理创建员工撞库确认框、商户详情
// 「添加管理员」跨租户分支）只允许挂这一个控件；options 数组的唯一 owner 是
// `frontend-pc/src/utils/inviteKind.js`，页面内禁止再写一份。
import { Select } from 'antd'
import { INVITE_KIND_OPTIONS } from '../utils/inviteKind'

export default function InviteKindSelect(props) {
  return <Select options={INVITE_KIND_OPTIONS} {...props} />
}
