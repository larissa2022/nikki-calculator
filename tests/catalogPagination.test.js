import test from 'node:test'
import assert from 'node:assert/strict'
import { CLOTHES_CATALOG_SELECT, dedupeRowsById, fetchRowsConcurrently } from '../src/utils/catalogPagination.js'

test('CLOTHES_CATALOG_SELECT 精简了无用 created_at 且保留全部前端所需字段', () => {
  assert.equal(CLOTHES_CATALOG_SELECT.includes('created_at'), false)
  for (const field of ['id', 'name', 'category', 'stars', 'tags', 'scores', 'game_id', 'suit_id', 'temp_suit_name', 'suits(name)']) {
    assert.equal(CLOTHES_CATALOG_SELECT.includes(field), true, `missing ${field}`)
  }
})

test('fetchRowsConcurrently 在已知 totalCount 时按并发上限拉取并保持有序去重', async () => {
  const total = 2500
  const allData = Array.from({ length: total }, (_, i) => ({ id: String(i + 1), name: `item-${i + 1}` }))
  let inFlight = 0
  let maxInFlight = 0
  const progressEvents = []

  const rows = await fetchRowsConcurrently({
    pageSize: 1000,
    concurrency: 2,
    totalCount: total,
    onProgress: p => progressEvents.push(p),
    fetchPage: async (from, to) => {
      inFlight += 1
      maxInFlight = Math.max(maxInFlight, inFlight)
      await new Promise(r => setTimeout(r, 15))
      inFlight -= 1
      return allData.slice(from, to + 1)
    }
  })

  assert.equal(rows.length, total)
  assert.equal(rows[0].id, '1')
  assert.equal(rows[total - 1].id, String(total))
  assert.equal(maxInFlight, 2)
  assert.equal(progressEvents[progressEvents.length - 1].loadedPages, 3)
  assert.equal(progressEvents[progressEvents.length - 1].totalPages, 3)
})

test('fetchRowsConcurrently 在拉取期间新增数据时自动补齐尾页', async () => {
  const allData = Array.from({ length: 2300 }, (_, i) => ({ id: String(i + 1) }))
  const rows = await fetchRowsConcurrently({
    pageSize: 1000,
    concurrency: 3,
    totalCount: 2000, // 模拟 count 时只有 2000，拉取时涨到了 2300
    fetchPage: async (from, to) => allData.slice(from, to + 1)
  })

  assert.equal(rows.length, 2300)
  assert.equal(rows[2299].id, '2300')
})

test('fetchRowsConcurrently 在 totalCount 未知时走并发批次探测拉取', async () => {
  const allData = Array.from({ length: 3200 }, (_, i) => ({ id: String(i + 1) }))
  let inFlight = 0
  let maxInFlight = 0

  const rows = await fetchRowsConcurrently({
    pageSize: 1000,
    concurrency: 6,
    totalCount: null,
    fetchPage: async (from, to) => {
      inFlight += 1
      maxInFlight = Math.max(maxInFlight, inFlight)
      await new Promise(r => setTimeout(r, 10))
      inFlight -= 1
      return allData.slice(from, to + 1)
    }
  })

  assert.equal(rows.length, 3200)
  assert.equal(maxInFlight, 4)
})

test('dedupeRowsById 保留最新记录并去重', () => {
  const res = dedupeRowsById([
    { id: '1', name: 'old' },
    { id: '2', name: 'two' },
    { id: '1', name: 'new' }
  ])
  assert.deepEqual(res, [
    { id: '1', name: 'new' },
    { id: '2', name: 'two' }
  ])
})
