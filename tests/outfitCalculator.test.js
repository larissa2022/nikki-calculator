import test from 'node:test'
import assert from 'node:assert/strict'
import { calcAccessoryPenalty, calculateBestOutfit, calculateItemWeightedScore } from '../src/utils/outfitCalculator.js'

test('单件加权分数按十属性求和并四舍五入', () => {
  const score = calculateItemWeightedScore(
    { scores: { simple: 1000, cute: 500, pure: 200 } },
    { simple: 1.5, cute: 2, pure: 0.7 }
  )
  assert.equal(score, 2640)
})

test('同时存在上衣与上装分类时归一化互斥，不重复计分', () => {
  const weights = { simple: 1 }
  const wardrobe = [
    { id: 'd1', name: '普通连衣裙', category: '连衣裙', scores: { simple: 3000 } },
    { id: 't1', name: '高分上衣', category: '上衣', scores: { simple: 2000 } },
    { id: 't2', name: '低分上装', category: '上装', scores: { simple: 1800 } },
    { id: 'b1', name: '高分下装', category: '下装', scores: { simple: 1900 } }
  ]
  const result = calculateBestOutfit(wardrobe, weights)
  const ids = result.items.map(i => i.id)
  assert.deepEqual(ids.sort(), ['b1', 't1'])
  assert.equal(result.totalScore, 3900)

  const dressWins = calculateBestOutfit([
    { id: 'd2', name: '超高连衣裙', category: '连衣裙', scores: { simple: 5000 } },
    ...wardrobe
  ], weights)
  assert.deepEqual(dressWins.items.map(i => i.id), ['d2'])
  assert.equal(dressWins.totalScore, 5000)
})

test('饰品惩罚超 19 件触底 0.2 时全前缀求全局最优，不提前截断', () => {
  assert.equal(calcAccessoryPenalty(3), 1)
  assert.equal(calcAccessoryPenalty(4), 0.95)
  assert.equal(calcAccessoryPenalty(19), 0.2)
  assert.equal(calcAccessoryPenalty(25), 0.2)

  // 构造 3 件高分饰品（各 1000）+ 25 件中等饰品（各 300）
  // 仅选 3 件总分 = 3000 * 1.0 = 3000；选第 4 件 = 3300 * 0.95 = 3135；
  // 中途第 18 件可能下降，但全部 28 件总分 = (3000 + 7500) * 0.2 = 2100（此例前段高），
  // 再构造 3 件 1000 + 25 件 700：3 件=3000，4 件=3700*0.95=3515...
  // 构造明确反超场景：前 3 件各 1000（3000），第 4~28 件（共 25 件）每件 600：
  // 第 4 件 3600*0.95=3420；若前 3 件各 1000，第 4 件 10（3010*0.95=2859.5 < 3000，局部下降），
  // 但如果第 4~30 件（共 27 件）每件 600 不可能比第 4 件大，因为已降序排列！
  // 真正反超场景：25 件均为 100 分：
  // 3件=300；4件=380；10件=1000*0.65=650；11件=1100*0.6=660；12件=1200*0.55=660；13件=1300*0.5=650（此处原循环 break 在 11 件 = 660！）
  // 但 35 件均为 100 分时：35 * 100 * 0.2 = 700 > 660！全局最优必须是全部 35 件！
  const accs = Array.from({ length: 35 }, (_, idx) => ({
    id: `acc-${idx}`,
    name: `饰品${idx}`,
    category: `饰品-部位${idx}`,
    scores: { simple: 100 }
  }))
  const res = calculateBestOutfit(accs, { simple: 1 })
  assert.equal(res.accCount, 35)
  assert.equal(res.penaltyRate, 20)
  assert.equal(res.totalScore, 700)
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
