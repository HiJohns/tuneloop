// #3562: 第二证件类型枚举/文案的唯一共享来源（H5 + weapp 三处入口复用）。
// 枚举与后端 validSecondDocType 逐字一致：student | teacher | work | other。
import { t } from '../i18n'

export const SECOND_DOC_TYPES = ['student', 'teacher', 'work', 'other']

export const SECOND_DOC_LABELS = {
  student: t('学生证'),
  teacher: t('教职工证'),
  work: t('工作证'),
  other: t('其他'),
}

export const SECOND_DOC_OPTIONS = SECOND_DOC_TYPES.map((code) => ({
  code,
  label: SECOND_DOC_LABELS[code],
}))

export function isValidSecondDocType(value) {
  return SECOND_DOC_TYPES.includes(String(value || '').trim())
}
