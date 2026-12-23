// src/utils/outfitCalculator.js
// 核心高分搭配计算纯函数（从 Calculator.vue 抽离，便于单元测试与维护）

const SCORE_KEYS = [
  'simple',
  'gorgeous',
  'cute',
  'mature',
  'active',
  'elegant',
  'pure',
  'sexy',
  'cool',
  'warm'
]

export const calcAccessoryPenalty = (count) => {
  if (count <= 3) return 1.0
  return Math.max(0.2, 1.0 - (count - 3) * 0.05)
}

export const calculateItemWeightedScore = (clothes, themeWeights = {}) => {
  const s = clothes?.scores || {}
  let score = 0
  for (const key of SCORE_KEYS) {
    score += (Number(s[key]) || 0) * (Number(themeWeights[key]) || 0)
  }
  return Math.round(score)
}

const isTopCategory = (category) => category === '上衣' || category === '上装'

export const calculateBestOutfit = (availableClothes = [], themeWeights = null) => {
  if (!Array.isArray(availableClothes) || availableClothes.length === 0 || !themeWeights) {
    return { items: [], totalScore: 0, penaltyRate: 100, accCount: 0 }
  }

  // 1. 计算每件服装加权分，按部位取最高分（统一归一化“上衣”与“上装”避免重复计分）
  const bestPerCategory = new Map()
  for (const clothes of availableClothes) {
    const rawCategory = String(clothes?.category || '').trim()
    if (!rawCategory) continue
    const slotKey = isTopCategory(rawCategory) ? '上装' : rawCategory
    const finalScore = calculateItemWeightedScore(clothes, themeWeights)
    const existing = bestPerCategory.get(slotKey)
    if (!existing || existing.finalScore < finalScore) {
      bestPerCategory.set(slotKey, { ...clothes, finalScore })
    }
  }

  // 2. 连衣裙 vs 上下装互斥逻辑
  const dress = bestPerCategory.get('连衣裙')
  const top = bestPerCategory.get('上装')
  const bottom = bestPerCategory.get('下装')
  const dressScore = dress ? dress.finalScore : 0
  const topBottomScore = (top ? top.finalScore : 0) + (bottom ? bottom.finalScore : 0)

  if (dressScore > topBottomScore) {
    bestPerCategory.delete('上装')
    bestPerCategory.delete('下装')
  } else {
    bestPerCategory.delete('连衣裙')
  }

  // 3. 分离基础部位与饰品
  const baseItems = []
  const accItems = []
  bestPerCategory.forEach((item, slotKey) => {
    if (slotKey.includes('饰品')) {
      if (item.finalScore > 0) accItems.push(item)
    } else {
      baseItems.push(item)
    }
  })

  // 4. 饰品惩罚全局最优前缀搜索（饰品数 > 19 后惩罚系数触底 0.2，全前缀遍历可避免局部早停）
  accItems.sort((a, b) => b.finalScore - a.finalScore)
  let bestAccCount = 0
  let bestAccTotal = 0
  let bestPenalty = 1.0
  let runningRawSum = 0

  for (let i = 0; i < accItems.length; i += 1) {
    const count = i + 1
    runningRawSum += accItems[i].finalScore
    const penalty = calcAccessoryPenalty(count)
    const totalWithPenalty = runningRawSum * penalty

    if (totalWithPenalty > bestAccTotal) {
      bestAccCount = count
      bestAccTotal = totalWithPenalty
      bestPenalty = penalty
    }
  }

  const selectedAccs = accItems
    .slice(0, bestAccCount)
    .map(item => ({ ...item, isAcc: true }))

  baseItems.sort((a, b) => b.finalScore - a.finalScore)
  const baseTotal = baseItems.reduce((sum, item) => sum + item.finalScore, 0)

  return {
    items: [...baseItems, ...selectedAccs],
    totalScore: Math.round(baseTotal + bestAccTotal),
    penaltyRate: Math.round(bestPenalty * 100),
    accCount: selectedAccs.length
  }
}
