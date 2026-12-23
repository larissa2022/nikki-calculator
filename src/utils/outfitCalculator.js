// src/utils/outfitCalculator.js
// 核心高分搭配计算纯函数（对齐《奇迹暖暖》搭配竞技场权威槽位、互斥、衰减曲线与特殊标签加分规则）

import { FULL_CATEGORIES } from './gameConstants.js'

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

const VALID_SLOT_SET = new Set(FULL_CATEGORIES)

// 《奇迹暖暖》官方饰品分段衰减系数表（1~3 件 100%，第 4 件起分段递减，16 件及以上恒定保底 40%）
export const ACC_PENALTY_TABLE = [
  1.0,   // 0
  1.0,   // 1
  1.0,   // 2
  1.0,   // 3
  0.95,  // 4
  0.9,   // 5
  0.825, // 6
  0.75,  // 7
  0.7,   // 8
  0.65,  // 9
  0.6,   // 10
  0.55,  // 11
  0.51,  // 12
  0.47,  // 13
  0.45,  // 14
  0.425, // 15
  0.4    // >= 16
]

// 各大类 A 级（优秀）基础分值，用于关卡特殊 Tag 加分计算
const A_GRADE_BASE_SCORE = {
  发型: 837,
  连衣裙: 3366,
  外套: 331.5,
  上装: 1678.5,
  下装: 1678.5,
  袜子: 502.5,
  鞋子: 667.5,
  饰品: 330,
  妆容: 168,
  萤光之灵: 325.5
}

// 17 个搭配竞技场主题中拥有官方隐藏 Tag 加分的主题规则
export const ARENA_STAGE_TAG_BONUSES = {
  绝色无双: [{ tag: '中式现代', multiplier: 1 }],
  清秀佳人: [{ tag: '中式现代', multiplier: 1 }]
}

const SPIRIT_TAG_ATTR_MAP = {
  简约: 'simple',
  华丽: 'gorgeous',
  可爱: 'cute',
  成熟: 'mature',
  活泼: 'active',
  优雅: 'elegant',
  清纯: 'pure',
  性感: 'sexy',
  清凉: 'cool',
  保暖: 'warm'
}

const SPIRIT_ATTR_TAG_RE = /^(简约|华丽|可爱|成熟|活泼|优雅|清纯|性感|清凉|保暖)\+(\d+(?:\.\d+)?)$/

/**
 * 将历史图鉴中不同分隔符（如 `饰品-头饰·发饰`、`饰品-特殊*前景`）及旧别名（`上衣`、`袜子`）
 * 统一归一化到 34 个真实游戏穿戴槽位；非标准测试/脏分类返回空字符串忽略。
 */
export const normalizeOutfitCategory = (rawCategory) => {
  const cleaned = String(rawCategory || '')
    .trim()
    .replace(/\s+/g, '')
    .replace(/[·*]/g, '-')
  if (!cleaned) return ''
  if (cleaned === '上衣' || cleaned === '上装') return '上装'
  if (cleaned === '袜子') return '袜子-袜子'
  if (cleaned === '饰品-头饰') return '饰品-头饰-发饰'
  if (cleaned === '饰品-颈饰') return '饰品-颈饰-项链'
  return VALID_SLOT_SET.has(cleaned) ? cleaned : ''
}

export const calcAccessoryPenalty = (count) => {
  if (count <= 0) return 1.0
  if (count < ACC_PENALTY_TABLE.length) return ACC_PENALTY_TABLE[count]
  return 0.4
}

const parseClothingTags = (rawTags) => {
  if (!rawTags) return []
  const list = Array.isArray(rawTags) ? rawTags : [rawTags]
  return [
    ...new Set(
      list
        .flatMap(v => String(v || '').split(/[,，、;；/]+/))
        .map(t => t.trim())
        .filter(Boolean)
    )
  ]
}

const calculateSpiritAttrBonus = (tagsList, themeWeights) => {
  if (!tagsList.length || !themeWeights) return 0
  let bonus = 0
  for (const tag of tagsList) {
    const match = SPIRIT_ATTR_TAG_RE.exec(tag)
    if (!match) continue
    const attrKey = SPIRIT_TAG_ATTR_MAP[match[1]]
    if (attrKey && (Number(themeWeights[attrKey]) || 0) > 0) {
      bonus += Number(match[2]) || 0
    }
  }
  return bonus
}

export const calculateStageTagBonus = (slotKey, rawTags, themeWeights = {}, themeName = '') => {
  const cleanTheme = String(themeName || '').replace(/^竞技场\s*[:：]\s*/, '').trim()
  const rules = ARENA_STAGE_TAG_BONUSES[cleanTheme]
  if (!rules || !rules.length) return 0

  const tagsList = Array.isArray(rawTags) ? rawTags : parseClothingTags(rawTags)
  if (!tagsList.length) return 0

  const broad = slotKey.startsWith('饰品')
    ? '饰品'
    : slotKey.startsWith('袜子')
      ? '袜子'
      : slotKey
  const baseA = A_GRADE_BASE_SCORE[broad] || 0
  if (!baseA) return 0

  let weightSum = 0
  for (const key of SCORE_KEYS) {
    weightSum += Math.abs(Number(themeWeights?.[key]) || 0)
  }
  if (weightSum <= 0) return 0

  let total = 0
  for (const rule of rules) {
    if (tagsList.includes(rule.tag)) {
      total += weightSum * baseA * (Number(rule.multiplier) || 1)
    }
  }
  return Math.round(total)
}

export const calculateItemWeightedScore = (clothes, themeWeights = {}, options = {}) => {
  const s = clothes?.scores || {}
  let rawWeighted = 0
  for (const key of SCORE_KEYS) {
    rawWeighted += (Number(s[key]) || 0) * (Number(themeWeights?.[key]) || 0)
  }

  const slotKey = normalizeOutfitCategory(clothes?.category)
  const tagsList = parseClothingTags(clothes?.tags)
  if (slotKey === '萤光之灵' && tagsList.length > 0) {
    rawWeighted += calculateSpiritAttrBonus(tagsList, themeWeights)
  }

  const baseScore = Math.round(rawWeighted)
  const bonusScore = slotKey && options?.themeName
    ? calculateStageTagBonus(slotKey, tagsList, themeWeights, options.themeName)
    : 0

  return baseScore + bonusScore
}

const evaluateItem = (clothes, slotKey, themeWeights, themeName) => {
  const s = clothes?.scores || {}
  let rawWeighted = 0
  for (const key of SCORE_KEYS) {
    rawWeighted += (Number(s[key]) || 0) * (Number(themeWeights?.[key]) || 0)
  }

  const tagsList = parseClothingTags(clothes?.tags)
  if (slotKey === '萤光之灵' && tagsList.length > 0) {
    rawWeighted += calculateSpiritAttrBonus(tagsList, themeWeights)
  }

  const baseScore = Math.round(rawWeighted)
  const bonusScore = themeName
    ? calculateStageTagBonus(slotKey, tagsList, themeWeights, themeName)
    : 0

  return {
    ...clothes,
    rawCategory: clothes?.category,
    category: slotKey,
    baseScore,
    bonusScore,
    finalScore: baseScore + bonusScore
  }
}

const solveBestAccessoriesForPool = (accCandidatesBySlot, excludedSlots) => {
  const activeSlots = []
  for (const [slotKey, cands] of accCandidatesBySlot.entries()) {
    if (!excludedSlots.has(slotKey) && cands.length > 0) {
      activeSlots.push(cands)
    }
  }

  let bestTotal = 0
  let bestPenalty = 1.0
  let bestItems = []

  for (let k = 1; k <= activeSlots.length; k += 1) {
    const penalty = calcAccessoryPenalty(k)
    const bestForEachSlot = []

    for (const cands of activeSlots) {
      let chosen = cands[0]
      let chosenEff = chosen.baseScore * penalty + chosen.bonusScore
      for (let idx = 1; idx < cands.length; idx += 1) {
        const eff = cands[idx].baseScore * penalty + cands[idx].bonusScore
        if (eff > chosenEff || (eff === chosenEff && cands[idx].finalScore > chosen.finalScore)) {
          chosen = cands[idx]
          chosenEff = eff
        }
      }
      if (chosenEff > 0) {
        bestForEachSlot.push({ item: chosen, eff: chosenEff })
      }
    }

    if (bestForEachSlot.length < k) break

    bestForEachSlot.sort((a, b) => b.eff - a.eff || b.item.finalScore - a.item.finalScore)
    const topK = bestForEachSlot.slice(0, k)

    let sumBase = 0
    let sumBonus = 0
    for (const entry of topK) {
      sumBase += entry.item.baseScore
      sumBonus += entry.item.bonusScore
    }
    const totalAtK = sumBase * penalty + sumBonus

    if (totalAtK > bestTotal) {
      bestTotal = totalAtK
      bestPenalty = penalty
      bestItems = topK.map(entry => ({ ...entry.item, isAcc: true }))
    }
  }

  return {
    accTotal: bestTotal,
    penalty: bestPenalty,
    selectedAccs: bestItems
  }
}

export const calculateBestOutfit = (availableClothes = [], themeWeights = null, options = {}) => {
  if (!Array.isArray(availableClothes) || availableClothes.length === 0 || !themeWeights) {
    return { items: [], totalScore: 0, penaltyRate: 100, accCount: 0 }
  }

  const themeName = options?.themeName || ''
  const bestBaseBySlot = new Map()
  // 对饰品槽位分别维护纯属性最高件与带 Tag 加分最高件（Pareto 最优前沿至多 2 件），保证任意衰减系数下严格最优
  const accSlotBestBase = new Map()
  const accSlotBestBonus = new Map()

  for (const clothes of availableClothes) {
    const slotKey = normalizeOutfitCategory(clothes?.category)
    if (!slotKey) continue

    const evaluated = evaluateItem(clothes, slotKey, themeWeights, themeName)

    if (slotKey.startsWith('饰品-')) {
      if (evaluated.finalScore <= 0) continue

      const prevBase = accSlotBestBase.get(slotKey)
      if (
        !prevBase ||
        evaluated.baseScore > prevBase.baseScore ||
        (evaluated.baseScore === prevBase.baseScore && evaluated.bonusScore > prevBase.bonusScore)
      ) {
        accSlotBestBase.set(slotKey, evaluated)
      }

      if (evaluated.bonusScore > 0) {
        const prevBonus = accSlotBestBonus.get(slotKey)
        if (
          !prevBonus ||
          evaluated.finalScore > prevBonus.finalScore ||
          (evaluated.finalScore === prevBonus.finalScore && evaluated.baseScore > prevBonus.baseScore)
        ) {
          accSlotBestBonus.set(slotKey, evaluated)
        }
      }
    } else {
      const existing = bestBaseBySlot.get(slotKey)
      if (!existing || existing.finalScore < evaluated.finalScore) {
        bestBaseBySlot.set(slotKey, evaluated)
      }
    }
  }

  // 1. 基础部件互斥：连衣裙 vs 上装 + 下装（同分时优先保留单件连衣裙）
  const dress = bestBaseBySlot.get('连衣裙')
  const top = bestBaseBySlot.get('上装')
  const bottom = bestBaseBySlot.get('下装')
  const dressScore = dress ? dress.finalScore : 0
  const topBottomScore = (top ? top.finalScore : 0) + (bottom ? bottom.finalScore : 0)

  if (topBottomScore > dressScore) {
    bestBaseBySlot.delete('连衣裙')
  } else {
    bestBaseBySlot.delete('上装')
    bestBaseBySlot.delete('下装')
  }

  const baseItems = [...bestBaseBySlot.values()].filter(item => item.finalScore > 0)
  baseItems.sort((a, b) => b.finalScore - a.finalScore)
  const baseTotal = baseItems.reduce((sum, item) => sum + item.finalScore, 0)

  // 2. 组装各饰品槽位候选集并处理手持物互斥：饰品-手持-双 vs (饰品-手持-右 + 饰品-手持-左)
  const accCandidatesBySlot = new Map()
  const allAccSlots = new Set([...accSlotBestBase.keys(), ...accSlotBestBonus.keys()])
  for (const slotKey of allAccSlots) {
    const c1 = accSlotBestBase.get(slotKey)
    const c2 = accSlotBestBonus.get(slotKey)
    if (c1 && c2 && c1.id !== c2.id) {
      accCandidatesBySlot.set(slotKey, [c1, c2])
    } else if (c1 || c2) {
      accCandidatesBySlot.set(slotKey, [c1 || c2])
    }
  }

  const singleHandPlan = solveBestAccessoriesForPool(
    accCandidatesBySlot,
    new Set(['饰品-手持-双'])
  )
  const bothHandPlan = solveBestAccessoriesForPool(
    accCandidatesBySlot,
    new Set(['饰品-手持-右', '饰品-手持-左'])
  )

  const winningPlan = bothHandPlan.accTotal > singleHandPlan.accTotal
    ? bothHandPlan
    : singleHandPlan

  return {
    items: [...baseItems, ...winningPlan.selectedAccs],
    totalScore: Math.round(baseTotal + winningPlan.accTotal),
    penaltyRate: Number((winningPlan.penalty * 100).toFixed(1)),
    accCount: winningPlan.selectedAccs.length
  }
}
