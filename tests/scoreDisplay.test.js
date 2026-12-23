import assert from 'node:assert/strict'
import test from 'node:test'

import { formatScoresForDisplay, formatScoresSummaryText, resolveGradeFromScore } from '../src/utils/scoreDisplay.js'

test('严格按照原属性顺序与计分矩阵还原中文属性与档位，不暴露英文键', () => {
  const dressScores = {
    cool: 4305,
    cute: 4305,
    pure: 4305,
    active: 4305,
    simple: 4305,
    warm: 0,
    mature: 0,
    sexy: 0,
    elegant: 0,
    gorgeous: 0
  }

  const items = formatScoresForDisplay(dressScores, '连衣裙')
  assert.deepEqual(
    items.map(i => `${i.label} ${i.displayValue}`),
    ['简约 完美', '活泼 完美', '可爱 完美', '清纯 完美', '清凉 完美']
  )
  assert.equal(
    formatScoresSummaryText(dressScores, '连衣裙'),
    '简约 完美 · 活泼 完美 · 可爱 完美 · 清纯 完美 · 清凉 完美'
  )
})

test('按大类分类精确匹配不同档位，非标准分值保底展示数值且仍为中文属性名', () => {
  assert.equal(resolveGradeFromScore('发型', 1674), '完美++')
  assert.equal(resolveGradeFromScore('饰品-头饰-发饰', 213), '一般')
  assert.equal(resolveGradeFromScore('袜子-袜套', 789), '完美+')

  const fallback = formatScoresForDisplay({ gorgeous: 9999, warm: 663 }, '外套')
  assert.deepEqual(
    fallback.map(i => `${i.label} ${i.displayValue}`),
    ['华丽 9999', '保暖 完美++']
  )
})
