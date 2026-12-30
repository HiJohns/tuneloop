// #2393：维修师档案编辑字段（从已下线的独立档案页抽取的共享实现，禁止复制第二份）。
// 承载：个人照片（PhotoUploader 暂存文件，保存时经媒体管线 FormData 上传）、
// 详细介绍（ReactQuill 富文本）、专长与年限（Form.List craft + years）。
import { Button, Form, Input, InputNumber, Space } from 'antd'
import { PlusOutlined } from '@ant-design/icons'
import ReactQuill from 'react-quill'
import PhotoUploader from './PhotoUploader'

export default function TechnicianProfileFields({ photoUrl = '', onSelectPhoto }) {
  return (
    <>
      <Form.Item label="个人照片">
        <PhotoUploader photoUrl={photoUrl} onSelect={onSelectPhoto} />
      </Form.Item>
      <Form.Item name="bio" label="详细介绍">
        <ReactQuill theme="snow" style={{ background: '#fff' }} placeholder="如：钢琴维修 12 年 · 小提琴维修 8 年，擅长音色调整" />
      </Form.Item>
      <Form.Item label="专长与年限">
        <Form.List name="experience">
          {(fields, { add, remove }) => (
            <>
              {fields.map(({ key, name, ...rest }) => (
                <Space key={key} style={{ display: 'flex', marginBottom: 8 }} align="baseline">
                  <Form.Item {...rest} name={[name, 'craft']} rules={[{ required: true, message: '填写专长' }]} style={{ marginBottom: 0 }}>
                    <Input placeholder="专长（如 钢琴）" style={{ width: 200 }} />
                  </Form.Item>
                  <Form.Item {...rest} name={[name, 'years']} style={{ marginBottom: 0 }}>
                    <InputNumber placeholder="年限" min={0} max={80} style={{ width: 100 }} />
                  </Form.Item>
                  <Button type="link" danger onClick={() => remove(name)}>删除</Button>
                </Space>
              ))}
              <Button type="dashed" onClick={() => add({ craft: '', years: undefined })} icon={<PlusOutlined />}>添加专长</Button>
            </>
          )}
        </Form.List>
      </Form.Item>
    </>
  )
}
