import test from 'node:test'
import assert from 'node:assert/strict'
import { FULL_CATEGORIES } from '../src/utils/gameConstants.js'
import {
  calcAccessoryPenalty,
  calculateBestOutfit,
  calculateItemWeightedScore,
  calculateStageTagBonus,
  normalizeOutfitCategory
} from '../src/utils/outfitCalculator.js'

test('单件加权分数按十属性求和并四舍五入，同时支持萤光之灵属性标签直加分', () => {
  const score = calculateItemWeightedScore(
    { category: '连衣裙', scores: { simple: 1000, cute: 500, pure: 200 } },
    { simple: 1.5, cute: 2, pure: 0.7 }
  )
  assert.equal(score, 2640)

  const spiritMatched = calculateItemWeightedScore(
    { category: '萤光之灵', tags: '清凉+1200', scores: { cool: 500, cute: 300 } },
    { cool: 1.33, cute: 1.0, warm: 0 }
  )
  // 500 * 1.33 + 300 * 1.0 + 1200 = 665 + 300 + 1200 = 2165
  assert.equal(spiritMatched, 2165)

  const spiritUnmatched = calculateItemWeightedScore(
    { category: '萤光之灵', tags: '保暖+1200', scores: { cool: 500 } },
    { cool: 1.33, warm: 0 }
  )
  assert.equal(spiritUnmatched, 665)
})

test('分类归一化：中圆点/星号饰品、上衣与未细分袜子均归入唯一槽位，非法测试分类被过滤', () => {
  assert.equal(normalizeOutfitCategory('饰品-头饰·发饰'), '饰品-头饰-发饰')
  assert.equal(normalizeOutfitCategory('饰品-特殊*前景'), '饰品-特殊-前景')
  assert.equal(normalizeOutfitCategory('上衣'), '上装')
  assert.equal(normalizeOutfitCategory('袜子'), '袜子-袜子')
  assert.equal(normalizeOutfitCategory('DB13 测试分类'), '')

  const wardrobe = [
    { id: 'acc-hyphen', name: '连字符发饰', category: '饰品-头饰-发饰', scores: { simple: 1000 } },
    { id: 'acc-dot', name: '中圆点更高分发饰', category: '饰品-头饰·发饰', scores: { simple: 1500 } },
    { id: 'sock-legacy', name: '旧版大网袜', category: '袜子', scores: { simple: 1200 } },
    { id: 'sock-std', name: '标准袜子', category: '袜子-袜子', scores: { simple: 1100 } },
    { id: 'sock-anklet', name: '标准袜套', category: '袜子-袜套', scores: { simple: 900 } },
    { id: 'dirty', name: '测试脏分类', category: 'DB13 测试分类', scores: { simple: 99999 } }
  ]

  const res = calculateBestOutfit(wardrobe, { simple: 1 })
  assert.equal(res.accCount, 1)
  assert.deepEqual(res.items.map(i => i.id), ['sock-legacy', 'sock-anklet', 'acc-dot'])
  assert.equal(res.items.find(i => i.id === 'acc-dot').category, '饰品-头饰-发饰')
  assert.equal(res.items.find(i => i.id === 'sock-legacy').category, '袜子-袜子')
  assert.equal(res.totalScore, 1200 + 900 + 1500)
})

test('同时存在上衣与上装分类时归一化互斥，并与连衣裙正确二选一', () => {
  const weights = { simple: 1 }
  const wardrobe = [
    { id: 'd1', name: '普通连衣裙', category: '连衣裙', scores: { simple: 3000 } },
    { id: 't1', name: '高分上衣', category: '上衣', scores: { simple: 2000 } },
    { id: 't2', name: '低分上装', category: '上装', scores: { simple: 1800 } },
    { id: 'b1', name: '高分下装', category: '下装', scores: { simple: 1900 } }
  ]
  const result = calculateBestOutfit(wardrobe, weights)
  assert.deepEqual(result.items.map(i => i.id).sort(), ['b1', 't1'])
  assert.equal(result.totalScore, 3900)

  const dressWins = calculateBestOutfit([
    { id: 'd2', name: '超高连衣裙', category: '连衣裙', scores: { simple: 5000 } },
    ...wardrobe
  ], weights)
  assert.deepEqual(dressWins.items.map(i => i.id), ['d2'])
  assert.equal(dressWins.totalScore, 5000)
})

test('手持物互斥：双手持与左右单手持互斥，全饰品同时存在双格式时封顶最多 23 件且系数保底 40%', () => {
  assert.equal(calcAccessoryPenalty(3), 1.0)
  assert.equal(calcAccessoryPenalty(4), 0.95)
  assert.equal(calcAccessoryPenalty(6), 0.825)
  assert.equal(calcAccessoryPenalty(12), 0.51)
  assert.equal(calcAccessoryPenalty(15), 0.425)
  assert.equal(calcAccessoryPenalty(16), 0.4)
  assert.equal(calcAccessoryPenalty(23), 0.4)

  const allAccCategories = FULL_CATEGORIES.filter(c => c.startsWith('饰品-'))
  assert.equal(allAccCategories.length, 24)

  // 同时灌入 24 个连字符饰品 + 21 个中圆点同部位饰品（模拟生产库 45 个原始分类），每件 1000 分
  const mixedWardrobe = []
  allAccCategories.forEach((cat, idx) => {
    mixedWardrobe.push({
      id: `std-${idx}`,
      name: `标准${cat}`,
      category: cat,
      scores: { simple: 1000 }
    })
    if (cat.split('-').length === 3) {
      const dotCat = cat.replace(/^饰品-([^-]+)-(.+)$/, '饰品-$1·$2')
      mixedWardrobe.push({
        id: `dot-${idx}`,
        name: `圆点${dotCat}`,
        category: dotCat,
        scores: { simple: 1000 }
      })
    }
  })

  // 左手持(1000) + 右手持(1000) = 2000 > 双手持(1000)，因此选左右单手持，总饰品严格封顶 23 件，系数 40%
  const resSingleWins = calculateBestOutfit(mixedWardrobe, { simple: 1 })
  assert.equal(resSingleWins.accCount, 23)
  assert.equal(resSingleWins.penaltyRate, 40)
  assert.equal(resSingleWins.totalScore, Math.round(23 * 1000 * 0.4))
  assert.ok(!resSingleWins.items.some(i => i.category === '饰品-手持-双'))

  // 若双手持分数极高（例如 3500 > 1000 + 1000），则自动切换为佩戴双手持并卸下左右手持，总饰品 22 件
  const resBothWins = calculateBestOutfit([
    ...mixedWardrobe,
    { id: 'super-both', name: '神级双手持', category: '饰品-手持·双', scores: { simple: 3500 } }
  ], { simple: 1 })
  assert.equal(resBothWins.accCount, 22)
  assert.equal(resBothWins.penaltyRate, 40)
  assert.ok(resBothWins.items.some(i => i.id === 'super-both' && i.category === '饰品-手持-双'))
  assert.ok(!resBothWins.items.some(i => i.category === '饰品-手持-右' || i.category === '饰品-手持-左'))
})

test('竞技场绝色无双与清秀佳人支持中式现代隐藏 Tag 加分，且饰品 Tag 加分不受衰减系数打折', () => {
  const weights = { gorgeous: 1.33, elegant: 1.33, mature: 1, pure: 1.33, warm: 0.67 }
  // 权重总和 = 5.66；连衣裙 A 级 = 3366 -> Tag 加分 = round(5.66 * 3366) = 19052
  // 饰品 A 级 = 330 -> Tag 加分 = round(5.66 * 330) = 1868
  assert.equal(calculateStageTagBonus('连衣裙', '中式现代', weights, '绝色无双'), 19052)
  assert.equal(calculateStageTagBonus('饰品-耳饰', '中式现代, 旗袍', weights, '清秀佳人'), 1868)
  assert.equal(calculateStageTagBonus('连衣裙', '中式现代', weights, '海边派对的搭配'), 0)

  // 构造 16 个普通饰品槽位（令系数达 0.4），并在耳饰槽位放一件高白值无 Tag 耳饰(2200) vs 中白值带中式现代耳饰(1000 + 1868)
  // 在 0.4 衰减下：无 Tag 耳饰有效贡献 = 2200 * 0.4 = 880；带 Tag 耳饰有效贡献 = 1000 * 0.4 + 1868 = 2268！
  const accSlots = FULL_CATEGORIES.filter(c => c.startsWith('饰品-') && c !== '饰品-手持-双').slice(0, 16)
  const items = accSlots.map((cat, idx) => ({
    id: `plain-${idx}`,
    name: `普通${cat}`,
    category: cat,
    scores: { gorgeous: 1000 }
  }))
  items.push(
    { id: 'ear-high-raw', name: '高白值无Tag耳饰', category: '饰品-耳饰', scores: { gorgeous: 1654.135 } }, // ~2200
    { id: 'ear-tagged', name: '中式现代耳饰', category: '饰品-耳饰', tags: '中式现代', scores: { gorgeous: 751.88 } } // ~1000
  )

  const resTagStage = calculateBestOutfit(items, weights, { themeName: '绝色无双' })
  assert.ok(resTagStage.items.some(i => i.id === 'ear-tagged'), '绝色无双下应优先选中中式现代 Tag 耳饰')

  const resNormalStage = calculateBestOutfit(items, weights, { themeName: '宫廷歌舞会' })
  assert.ok(resNormalStage.items.some(i => i.id === 'ear-high-raw'), '无 Tag 加分主题下应选中高白值耳饰')
})

test('忽略空分类服装且不强制塞入 0 分饰品', () => {
  const res = calculateBestOutfit([
    { id: 'bad', name: '无分类脏数据', category: '', scores: { simple: 999 } },
    { id: 'zero-acc', name: '零分饰品', category: '饰品-耳饰', scores: { simple: 0 } },
    { id: 'hair', name: '高分发型', category: '发型', scores: { simple: 800 } }
  ], { simple: 1 })

  assert.deepEqual(res.items.map(i => i.id), ['hair'])
  assert.equal(res.accCount, 0)
  assert.equal(res.totalScore, 800)
})
