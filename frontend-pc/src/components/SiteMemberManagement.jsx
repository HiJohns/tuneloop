import { useState, useEffect } from 'react';
import { Table, Button, Space, message, Popconfirm, Select, Input, Tag, Typography } from 'antd';
import { PlusOutlined, DeleteOutlined, SearchOutlined } from '@ant-design/icons';
import api, { adminApi, transferApi } from '../services/api';
import { userFacingErrorMessage } from '../services/apiError';
import { formatBeijingDate } from '../utils/date';
import SiteMemberApplyModal from './SiteMemberApplyModal';
import { ADD_MEMBER_LABEL } from '../utils/siteMemberEntry';
import { readCachedBusinessRole } from '../utils/businessRole';

const SITE_ROLES = ['site_admin', 'site_member']; // #2122：维修师直属商户，网点不再创建/管理维修师

const roleToCode = (role) => {
  if (!role) return 'site_member'
  const map = { Staff: 'site_member', Manager: 'site_admin' }
  return map[role] || role
}

// #1938: 参数化以复用——membersBase 支持中转中心（/admin/transit-sites）；
// roles 注入静态角色（中转仅两类，且 /admin/roles 权限门与中转中心不同）。
//
// #3492：添加成员表单/提交已迁入唯一共享弹窗 `SiteMemberApplyModal.jsx`；
// `/staff` 内嵌本组件时传 `showAddButton={false}`（外层页面已有唯一「添加成员」入口）。
const SiteMemberManagement = ({
  siteId,
  onRefresh,
  membersBase = '/sites',
  roles = null,
  showAddButton = true,
}) => {
  const [members, setMembers] = useState([]);
  const [loading, setLoading] = useState(false);
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(20);
  const [total, setTotal] = useState(0);
  const [modalVisible, setModalVisible] = useState(false);
  const [searchKeyword, setSearchKeyword] = useState('');
  const [availableRoles, setAvailableRoles] = useState([]);

  useEffect(() => {
    if (siteId) {
      fetchMembers();
      fetchRoles();
    }
  }, [siteId, page, pageSize]);

  const fetchRoles = async () => {
    // #1938: 调用方注入静态角色时优先使用（中转中心仅 site_admin/site_member）
    if (roles && roles.length > 0) {
      setAvailableRoles(roles);
      return;
    }
    try {
      const resp = await adminApi.listRoles({ page_size: 100 });
      if (resp.code === 20000) setAvailableRoles((resp.data?.list || []).filter(r => SITE_ROLES.includes(r.code)));
    } catch { /* non-critical */ }
  };

  const fetchMembers = async () => {
    setLoading(true);
    try {
      const response = await api.get(`${membersBase}/${siteId}/members`, { params: { page, page_size: pageSize } });
      if (response && response.code === 20000) {
        setMembers(response.data?.list || []);
        setTotal(response.data?.total || 0);
      }
    } catch (error) {
      message.error('获取成员列表失败');
    } finally {
      setLoading(false);
    }
  };

  // #2035: 多角色提交（role=主，roles=全集）
  const handleUpdateRole = async (userId, roles) => {
    const list = Array.isArray(roles) ? roles.filter(Boolean) : [roles].filter(Boolean)
    if (list.length === 0) {
      message.warning('至少保留一个角色')
      return
    }
    try {
      const resp = await api.put(`${membersBase}/${siteId}/members/${userId}`, { role: list[0], roles: list });
      if (resp.code === 20000) {
        message.success('角色已更新');
        fetchMembers();
        onRefresh && onRefresh();
      } else {
        // #2485 D1：UpdateMemberRole 只导出 40001/40400/50000/20000，
        // 业务可纠正持久提示分支不可达 → 保持瞬时 toast。
        message.error(resp.message || '更新角色失败');
      }
    } catch { message.error('更新角色失败') }
  };

  const handleRemoveMember = async (userId) => {
    try {
      const response = await api.delete(`${membersBase}/${siteId}/members/${userId}`);
      if (response.code === 20000) {
        message.success('成员移除成功');
        fetchMembers();
        onRefresh && onRefresh();
      }
    } catch (error) {
      message.error('移除成员失败');
    }
  };

  // #3623：网点管理员不再直接移除成员，只能提交转出申请，由商户管理员审批。
  const businessRole = readCachedBusinessRole();
  const canRequestTransfer = membersBase === '/sites' && businessRole === 'site_admin';

  const handleTransferRequest = async (userId) => {
    try {
      const response = await transferApi.create(siteId, userId, {});
      if (response && (response.code === 20100 || response.code === 20000)) {
        message.success('转出申请已提交，等待商户管理员审批');
        fetchMembers();
        onRefresh && onRefresh();
      } else {
        message.error(response?.message || '提交转出申请失败');
      }
    } catch (error) {
      message.error(userFacingErrorMessage(error, '提交转出申请失败'));
    }
  };

  const filteredMembers = searchKeyword
    ? members.filter(m =>
        (m.user_name || '').toLowerCase().includes(searchKeyword.toLowerCase()) ||
        (m.user_email || '').toLowerCase().includes(searchKeyword.toLowerCase())
      )
    : members;

  const columns = [
    {
      title: '姓名',
      dataIndex: 'user_name',
      key: 'user_name',
    },
    {
      title: '邮箱',
      dataIndex: 'user_email',
      key: 'user_email',
    },
    {
      title: '角色',
      key: 'role',
      render: (_, record) => {
        // #2035: 多选编辑；roles 全集优先，回退主 role
        const all = (Array.isArray(record.roles) && record.roles.length > 0)
          ? record.roles.map(roleToCode)
          : [roleToCode(record.role)].filter(Boolean)
        return (
          <Select
            mode="multiple"
            value={all}
            onChange={(vals) => handleUpdateRole(record.user_id, vals)}
            size="small"
            style={{ minWidth: 200 }}
            placeholder="选择角色"
          >
            {availableRoles.map(r => (
              <Select.Option key={r.code} value={r.code}>
                {r.name}
              </Select.Option>
            ))}
          </Select>
        )
      },
    },
    {
      title: '加入时间',
      dataIndex: 'created_at',
      key: 'created_at',
      render: (date) => formatBeijingDate(date),
    },
    {
      title: '操作',
      key: 'actions',
      render: (_, record) => {
        if (!canRequestTransfer) {
          return (
            <Space>
              <Popconfirm
                title="移除该成员的本网点员工身份？"
                description="仅解除其本网点的员工身份，账户保留，可重新加入。"
                onConfirm={() => handleRemoveMember(record.user_id)}
              >
                <Button type="link" danger icon={<DeleteOutlined />}>移除</Button>
              </Popconfirm>
            </Space>
          );
        }
        const pending = record.transfer_status === 'pending';
        const rejected = record.transfer_status === 'rejected';
        return (
          <Space direction="vertical" size={4}>
            {pending && <Tag color="orange">转出审批中</Tag>}
            {rejected && (
              <>
                <Tag color="red">转出被拒绝</Tag>
                {record.transfer_reject_reason && (
                  <Typography.Text type="secondary" style={{ fontSize: 12 }}>
                    {record.transfer_reject_reason}
                  </Typography.Text>
                )}
              </>
            )}
            {!pending && (
              <Popconfirm
                title="提交转出申请？"
                description="审批前不会解除该成员身份；审批通过后由商户管理员按当前身份处理：仅解除本网点身份或商户级开除。"
                okText="确认转出"
                cancelText="取消"
                onConfirm={() => handleTransferRequest(record.user_id)}
              >
                <Button type="link">申请转出</Button>
              </Popconfirm>
            )}
          </Space>
        );
      },
    },
  ];

  return (
    <div>
      <div style={{ marginBottom: 16, display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <Input
          prefix={<SearchOutlined />}
          placeholder="搜索姓名或邮箱"
          allowClear
          style={{ width: 260 }}
          value={searchKeyword}
          onChange={(e) => setSearchKeyword(e.target.value)}
        />
        {showAddButton && (
          <Button type="primary" icon={<PlusOutlined />} onClick={() => setModalVisible(true)}>
            {ADD_MEMBER_LABEL}
          </Button>
        )}
      </div>

      {showAddButton && (
        <SiteMemberApplyModal
          open={modalVisible}
          siteId={siteId}
          membersBase={membersBase}
          roles={availableRoles.length > 0 ? availableRoles : roles}
          onClose={() => setModalVisible(false)}
          onAdded={() => {
            fetchMembers();
            onRefresh && onRefresh();
          }}
        />
      )}

      <Table
        columns={columns}
        dataSource={filteredMembers}
        loading={loading}
        rowKey="user_id"
        pagination={{
          current: page, pageSize, total, showSizeChanger: true,
          showTotal: (t) => `共 ${t} 条`,
          onChange: (p, ps) => { setPage(p); setPageSize(ps) },
        }}
        locale={{ emptyText: '暂无成员' }}
      />
    </div>
  );
};

export default SiteMemberManagement;
