// 图鉴并发分页拉取与去重工具（零副作用，供 main 热修与 2.0 复用）

export const CLOTHES_CATALOG_SELECT =
  'id, name, category, stars, tags, scores, game_id, suit_id, temp_suit_name, suits(name)'

export const dedupeRowsById = (rows) => {
  if (!Array.isArray(rows) || rows.length === 0) return []
  const byId = new Map()
  const withoutId = []

  for (const row of rows) {
    if (row && row.id !== null && row.id !== undefined) {
      byId.set(String(row.id), row)
    } else if (row) {
      withoutId.push(row)
    }
  }

  return [...byId.values(), ...withoutId]
}

export const fetchRowsConcurrently = async ({
  pageSize = 1000,
  concurrency = 6,
  totalCount = null,
  fetchPage,
  onProgress
}) => {
  const safePageSize = Math.max(1, Number(pageSize) || 1000)
  const safeConcurrency = Math.max(1, Math.min(10, Number(concurrency) || 6))

  const reportProgress = (loadedPages, totalPages) => {
    if (typeof onProgress !== 'function') return
    const percent = totalPages && totalPages > 0
      ? Math.min(99, Math.round((loadedPages / totalPages) * 100))
      : null
    onProgress({
      loadedPages,
      totalPages: totalPages || 0,
      percent
    })
  }

  // 路径 1：已知总条数 -> 并发拉取所有已知分片，并在末尾动态补齐新增尾页
  if (Number.isFinite(totalCount) && totalCount > 0) {
    const plannedPages = Math.ceil(totalCount / safePageSize)
    const pages = new Array(plannedPages)
    let nextPageIndex = 0
    let completedPages = 0

    reportProgress(0, plannedPages)

    const workerCount = Math.min(safeConcurrency, plannedPages)
    const runWorker = async () => {
      while (true) {
        const pageIndex = nextPageIndex
        if (pageIndex >= plannedPages) return
        nextPageIndex += 1

        const from = pageIndex * safePageSize
        const to = from + safePageSize - 1
        const pageRows = (await fetchPage(from, to)) || []
        pages[pageIndex] = pageRows
        completedPages += 1
        reportProgress(completedPages, plannedPages)
      }
    }

    await Promise.all(Array.from({ length: workerCount }, () => runWorker()))

    // 如果拉取期间新增了数据导致最后一页满页，继续向后补齐尾页
    let tailPageIndex = plannedPages
    while (true) {
      const prevPage = pages[tailPageIndex - 1]
      if (!prevPage || prevPage.length < safePageSize) break
      const from = tailPageIndex * safePageSize
      const to = from + safePageSize - 1
      const tailRows = (await fetchPage(from, to)) || []
      pages.push(tailRows)
      completedPages += 1
      reportProgress(completedPages, pages.length)
      tailPageIndex += 1
    }

    return dedupeRowsById(pages.flat())
  }

  // 路径 2：总条数未知（如 count 超时）-> 按并发批次探测拉取，仍显著快于逐页串行
  const fallbackBatchSize = Math.min(safeConcurrency, 4)
  const pages = []
  let batchStartPage = 0
  let completedPages = 0

  while (true) {
    const batchIndexes = Array.from({ length: fallbackBatchSize }, (_, i) => batchStartPage + i)
    const batchResults = await Promise.all(
      batchIndexes.map(async (pageIndex) => {
        const from = pageIndex * safePageSize
        const to = from + safePageSize - 1
        const pageRows = (await fetchPage(from, to)) || []
        completedPages += 1
        reportProgress(completedPages, 0)
        return pageRows
      })
    )

    let reachedEnd = false
    for (const pageRows of batchResults) {
      pages.push(pageRows)
      if (pageRows.length < safePageSize) {
        reachedEnd = true
        break
      }
    }

    if (reachedEnd) break
    batchStartPage += fallbackBatchSize
  }

  return dedupeRowsById(pages.flat())
}
