import { ATTRIBUTE_PAIRS } from './gameConstants.js'
import { GRADE_OPTIONS, SCORE_MATRIX, getBroadCategory } from '../composables/useScoreEngine.js'

const ATTR_KEY_TO_LABEL = Object.fromEntries(
  ATTRIBUTE_PAIRS.flatMap(pair => pair.options.map(opt => [opt.value, opt.label]))
)

const ATTR_LABEL_TO_KEY = Object.fromEntries(
  ATTRIBUTE_PAIRS.flatMap(pair => pair.options.map(opt => [opt.label, opt.value]))
)

export const resolveGradeFromScore = (category, rawScore) => {
  const score = Number(rawScore)
  if (!Number.isFinite(score) || score <= 0) return ''

  const broadCat = getBroadCategory(category)
  const matrix = SCORE_MATRIX[broadCat] || SCORE_MATRIX['饰品']

  for (const grade of GRADE_OPTIONS) {
    if (Math.abs(Number(matrix[grade]) - score) < 0.01) {
      return grade
    }
  }
  return ''
}

/**
 * 严格按照 ATTRIBUTE_PAIRS 顺序与 SCORE_MATRIX 配置，将 scores 对象转为中文属性 + 评级展示项。
 * 绝不修改原计算数据配置，也不向外暴露底层英文属性键。
 */
export const formatScoresForDisplay = (scores, category = '') => {
  if (!scores || typeof scores !== 'object') return []

  const results = []
  const usedKeys = new Set()

  for (const pair of ATTRIBUTE_PAIRS) {
    for (const opt of pair.options) {
      const valueByEn = Number(scores[opt.value] || 0)
      const valueByZh = Number(scores[opt.label] || 0)
      const val = valueByEn > 0 ? valueByEn : valueByZh

      if (val > 0) {
        usedKeys.add(opt.value)
        usedKeys.add(opt.label)
        const grade = resolveGradeFromScore(category, val)
        results.push({
          key: opt.value,
          label: opt.label,
          value: val,
          grade,
          displayValue: grade || String(val)
        })
      }
    }
  }

  // 兜底：若存在非标准键，尽量翻译中文名，绝不丢失信息
  for (const [rawKey, rawVal] of Object.entries(scores)) {
    const val = Number(rawVal || 0)
    if (val <= 0 || usedKeys.has(rawKey)) continue
    const normalizedKey = ATTR_LABEL_TO_KEY[rawKey] || rawKey
    const label = ATTR_KEY_TO_LABEL[normalizedKey] || rawKey
    const grade = resolveGradeFromScore(category, val)
    results.push({
      key: normalizedKey,
      label,
      value: val,
      grade,
      displayValue: grade || String(val)
    })
  }

  return results
}

export const formatScoresSummaryText = (scores, category = '') => {
  const items = formatScoresForDisplay(scores, category)
  if (!items.length) return '（未填）'
  return items.map(item => `${item.label} ${item.displayValue}`).join(' · ')
}
