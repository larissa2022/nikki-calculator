#!/usr/bin/env node
/**
 * Dry-run audit for seal100x live wardrobe data against Supabase public.clothes.
 *
 * Usage:
 *   SUPABASE_DEV_URL=https://tfwejruvdahonacyldrg.supabase.co \
 *   SUPABASE_DEV_ANON_KEY=<anon key> \
 *   node scripts/audit/seal100x-clothes-diff.mjs --target development --limit-samples 20
 *
 * Production SELECT-only audit requires both flags:
 *   SUPABASE_PROD_URL=https://fopyjewbsvusftpqbtml.supabase.co \
 *   SUPABASE_PROD_ANON_KEY=<anon key> \
 *   node scripts/audit/seal100x-clothes-diff.mjs --target production --confirm-production-readonly
 *
 * Optional:
 *   --json tmp/seal100x-clothes-diff.json
 *   --strict-count
 *
 * This script is read-only: it fetches upstream JavaScript, expands the live
 * wardrobe array, and reads Supabase with SELECT requests only.
 */

import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { createClient } from '@supabase/supabase-js'
import {
  assertAnonKeyOnly,
  assertExpectedSha256,
  assertStrictSupabaseUrl,
} from '../lib/seal100x-security.mjs'

const UPSTREAM_URL = 'https://seal100x.github.io/nikkiup2u3_data/wardrobe.js'
const EXPECTED_EXPANDED_COUNT = 36811
const DEV_PROJECT_REF = 'tfwejruvdahonacyldrg'
const PROD_PROJECT_REF = 'fopyjewbsvusftpqbtml'
const PAGE_SIZE = 1000
const TARGETS = new Set(['development', 'production'])

const TARGET_COLUMNS = [
  'id',
  'name',
  'category',
  'game_id',
  'stars',
  'tags',
  'scores',
  'suit_id',
  'temp_suit_name',
  'created_at',
  'updated_at',
]

const READ_ONLY_COLUMNS = new Set([
  'id',
  'category',
  'game_id',
  'suit_id',
  'temp_suit_name',
  'created_at',
  'updated_at',
])

const SOURCE_CONTEXT_FIELDS = [
  'source',
  'suit',
  'version',
  'setSource',
  'isNew',
]

const SCORE_KEYS = [
  'gorgeous',
  'simple',
  'elegant',
  'active',
  'mature',
  'cute',
  'sexy',
  'pure',
  'cool',
  'warm',
]

const SCORE_MATRIX = {
  '发型': { '完美++': 1674, '完美+': 1324.5, '完美': 1089, '优秀': 837, '不错': 682.5, '一般': 517.5, '失败': 0 },
  '连衣裙': { '完美++': 6732, '完美+': 5269.5, '完美': 4305, '优秀': 3366, '不错': 2749.5, '一般': 2100, '失败': 0 },
  '外套': { '完美++': 663, '完美+': 525, '完美': 423, '优秀': 331.5, '不错': 270, '一般': 213, '失败': 0 },
  '上装': { '完美++': 3357, '完美+': 2619, '完美': 2140.5, '优秀': 1678.5, '不错': 1369.5, '一般': 1041, '失败': 0 },
  '下装': { '完美++': 3357, '完美+': 2632.5, '完美': 2137.5, '优秀': 1678.5, '不错': 1357.5, '一般': 1041, '失败': 0 },
  '袜子': { '完美++': 1005, '完美+': 789, '完美': 648, '优秀': 502.5, '不错': 403.5, '一般': 305, '失败': 0 },
  '鞋子': { '完美++': 1335, '完美+': 1050, '完美': 855, '优秀': 667.5, '不错': 541.5, '一般': 423, '失败': 0 },
  '饰品': { '完美++': 660, '完美+': 526.5, '完美': 424.5, '优秀': 330, '不错': 271.5, '一般': 213, '失败': 0 },
  '妆容': { '完美++': 336, '完美+': 267, '完美': 213, '优秀': 168, '不错': 125, '一般': 85, '失败': 0 },
  '萤光之灵': { '完美++': 651, '完美+': 517.5, '完美': 421.5, '优秀': 325.5, '不错': 264, '一般': 200, '失败': 0 },
}

const GRADE_TO_LABEL = {
  C: '一般',
  B: '不错',
  A: '优秀',
  S: '完美',
  SS: '完美+',
  SSS: '完美++',
}

const parseArgs = (argv) => {
  const args = {
    target: 'development',
    confirmProductionReadonly: false,
    jsonPath: null,
    limitSamples: 20,
    strictCount: false,
    upstreamSha256: '',
    upstreamFile: '',
  }

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i]
    if (arg === '--json') {
      args.jsonPath = argv[i + 1]
      i += 1
    } else if (arg === '--target') {
      args.target = argv[i + 1]
      i += 1
    } else if (arg === '--confirm-production-readonly') {
      args.confirmProductionReadonly = true
    } else if (arg === '--limit-samples') {
      args.limitSamples = Number(argv[i + 1] || 20)
      i += 1
    } else if (arg === '--strict-count') {
      args.strictCount = true
    } else if (arg === '--upstream-sha256') {
      args.upstreamSha256 = argv[i + 1] || ''
      i += 1
    } else if (arg === '--upstream-file') {
      args.upstreamFile = argv[i + 1] || ''
      i += 1
    } else if (arg === '--help' || arg === '-h') {
      printUsage()
      process.exit(0)
    } else {
      throw new Error(`Unknown argument: ${arg}`)
    }
  }

  if (!TARGETS.has(args.target)) {
    throw new Error('--target must be development or production')
  }

  if (!Number.isInteger(args.limitSamples) || args.limitSamples < 0) {
    throw new Error('--limit-samples must be a non-negative integer')
  }

  return args
}

const printUsage = () => {
  console.log(`Usage:
  node scripts/audit/seal100x-clothes-diff.mjs --upstream-sha256 <64-hex> [--upstream-file <local.js>] [--target development] [--limit-samples 20] [--json tmp/seal100x-clothes-diff.json] [--strict-count]
  node scripts/audit/seal100x-clothes-diff.mjs --upstream-sha256 <64-hex> --target production --confirm-production-readonly [--limit-samples 20]

Required environment:
  SUPABASE_DEV_URL=https://${DEV_PROJECT_REF}.supabase.co
  SUPABASE_DEV_ANON_KEY=<development anon key>

Production environment:
  SUPABASE_PROD_URL=https://${PROD_PROJECT_REF}.supabase.co
  SUPABASE_PROD_ANON_KEY=<production anon key>

Fallback environment accepted only when the URL matches the development host:
  VITE_SUPABASE_URL
  VITE_SUPABASE_ANON_KEY`)
}

const loadEnvFileIfNeeded = () => {
  const envFiles = ['.env.local', '.env']
  for (const envFile of envFiles) {
    if (!existsSync(envFile)) continue
    const lines = readFileSync(envFile, 'utf8').split(/\r?\n/)
    for (const line of lines) {
      const trimmed = line.trim()
      if (!trimmed || trimmed.startsWith('#')) continue
      const eq = trimmed.indexOf('=')
      if (eq <= 0) continue
      const key = trimmed.slice(0, eq).trim()
      let value = trimmed.slice(eq + 1).trim()
      if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
        value = value.slice(1, -1)
      }
      if (!process.env[key]) process.env[key] = value
    }
  }
}

const getSupabaseEnv = (args) => {
  loadEnvFileIfNeeded()

  if (args.target === 'production') {
    if (!args.confirmProductionReadonly) {
      throw new Error('Production audit requires --confirm-production-readonly')
    }

    const url = process.env.SUPABASE_PROD_URL || ''
    const anonKey = process.env.SUPABASE_PROD_ANON_KEY || ''

    if (!url || !anonKey) {
      throw new Error('Missing production Supabase env: SUPABASE_PROD_URL and SUPABASE_PROD_ANON_KEY')
    }

    const normalizedUrl = assertStrictSupabaseUrl(url, PROD_PROJECT_REF, 'Production Supabase')

    assertAnonKeyOnly(anonKey)

    return {
      url: normalizedUrl,
      anonKey,
      target: 'production',
      projectRef: PROD_PROJECT_REF,
      productionReadOnlyConfirmed: true,
    }
  }

  const url = process.env.SUPABASE_DEV_URL || process.env.VITE_SUPABASE_URL || ''
  const anonKey = process.env.SUPABASE_DEV_ANON_KEY || process.env.VITE_SUPABASE_ANON_KEY || ''

  if (!url || !anonKey) {
    throw new Error('Missing development Supabase env: SUPABASE_DEV_URL and SUPABASE_DEV_ANON_KEY')
  }

  if (url.includes(PROD_PROJECT_REF)) {
    throw new Error(`Refusing to run development audit against production project ref ${PROD_PROJECT_REF}`)
  }

  const normalizedUrl = assertStrictSupabaseUrl(url, DEV_PROJECT_REF, 'Development Supabase')

  assertAnonKeyOnly(anonKey)

  return {
    url: normalizedUrl,
    anonKey,
    target: 'development',
    projectRef: DEV_PROJECT_REF,
    productionReadOnlyConfirmed: false,
  }
}

const assertSafeJsonPath = (jsonPath) => {
  if (!jsonPath) return null
  const normalized = jsonPath.replaceAll('\\', '/')
  if (!normalized.startsWith('tmp/') && !normalized.startsWith('.cache/')) {
    throw new Error('--json path must be under tmp/ or .cache/')
  }
  return resolve(jsonPath)
}

const fetchText = async (url) => {
  const response = await fetch(url)
  if (!response.ok) {
    throw new Error(`Failed to fetch ${url}: HTTP ${response.status}`)
  }
  return response.text()
}

const evaluateUpstreamInIsolatedProcess = (rawSource) => {
  // 在零环境变量、开启 Node --permission（禁用文件系统读写、子进程、worker）的隔离进程中展开数据。
  const runnerScript = [
    'const chunks = [];',
    'process.stdin.setEncoding("utf8");',
    'process.stdin.on("data", (c) => chunks.push(c));',
    'process.stdin.on("end", () => {',
    '  const raw = chunks.join("");',
    '  const fn = new Function(`${raw}\\nreturn { category, code2tag, code2suit, codewardrobe, wardrobe, wardrobe_lastupd };`);',
    '  const out = fn();',
    '  process.stdout.write(JSON.stringify(out));',
    '});',
  ].join('\n')

  const stdout = execFileSync(
    process.execPath,
    ['--permission', '-e', runnerScript],
    {
      input: rawSource,
      env: {},
      encoding: 'utf8',
      timeout: 30000,
      maxBuffer: 128 * 1024 * 1024,
    }
  )

  return JSON.parse(stdout)
}

const parseUpstream = async (args) => {
  const fetchTime = new Date().toISOString()
  const sourceLabel = args.upstreamFile ? resolve(args.upstreamFile) : UPSTREAM_URL
  const raw = args.upstreamFile
    ? readFileSync(resolve(args.upstreamFile), 'utf8')
    : await fetchText(UPSTREAM_URL)
  const hash = createHash('sha256').update(raw).digest('hex')

  assertExpectedSha256(args.upstreamSha256, hash, sourceLabel)

  const parsed = evaluateUpstreamInIsolatedProcess(raw)
  if (!parsed || !Array.isArray(parsed.wardrobe) || !Array.isArray(parsed.codewardrobe)) {
    throw new Error('Unable to parse seal100x wardrobe globals')
  }

  const rows = parsed.wardrobe.map(normalizeUpstreamRow)
  return {
    url: sourceLabel,
    fetchTime,
    sha256: hash,
    wardrobeLastUpdated: parsed.wardrobe_lastupd || null,
    rawCount: parsed.codewardrobe.length,
    expandedCount: parsed.wardrobe.length,
    categories: parsed.category || [],
    rows,
  }
}

const normalizeUpstreamRow = (row) => {
  const grades = {}
  for (let i = 0; i < SCORE_KEYS.length; i += 1) {
    grades[SCORE_KEYS[i]] = normalizeText(row[4 + i])
  }
  const tagsList = normalizeTagList(row[14])

  return {
    name: normalizeText(row[0]),
    category: normalizeText(row[1]),
    game_id: normalizeText(row[2]),
    stars: normalizeText(row[3]),
    scores: gradesToScores(normalizeText(row[1]), grades),
    grades,
    tags: formatTags(tagsList),
    tagsList,
    rawTags: row[14],
    source: normalizeText(row[15]),
    suit: normalizeText(row[16]),
    version: normalizeText(row[17]),
    setSource: normalizeText(row[18]),
    isNew: normalizeText(row[19]),
  }
}

const gradesToScores = (category, grades) => {
  const broadCategory = getBroadCategory(category)
  const matrix = SCORE_MATRIX[broadCategory] || SCORE_MATRIX['饰品']
  const scores = {}

  for (const key of SCORE_KEYS) {
    const grade = grades[key]
    const label = GRADE_TO_LABEL[grade]
    scores[key] = label ? matrix[label] || 0 : 0
  }

  return scores
}

const normalizeText = (value) => String(value ?? '').trim()

const normalizeTags = (value) => {
  return formatTags(normalizeTagList(value))
}

const normalizeTagList = (value) => {
  const values = Array.isArray(value) ? value : [value]
  return [...new Set(
    values
      .flatMap(expandTagValue)
      .map((tag) => tag.trim())
      .filter(Boolean)
  )].sort((a, b) => a.localeCompare(b, 'zh-Hans-CN'))
}

const expandTagValue = (value) => {
  if (value === null || value === undefined) return []
  if (Array.isArray(value)) return value.flatMap(expandTagValue)
  const text = normalizeText(value)
  if (!text || text === '[]') return []

  if (text.startsWith('[') && text.endsWith(']')) {
    try {
      const parsed = JSON.parse(text)
      if (Array.isArray(parsed)) return parsed.flatMap(expandTagValue)
    } catch {
      // Fall through to delimiter parsing for malformed legacy strings.
    }
  }

  return text
    .split(/[,，、;；/]+/)
    .map((tag) => tag.trim().replace(/^["']|["']$/g, ''))
    .filter(Boolean)
}

const formatTags = (tags) => {
  return tags.join(', ')
}

const formatRawTags = (value) => {
  if (Array.isArray(value)) return stableStringify(value)
  if (value && typeof value === 'object') return stableStringify(value)
  return normalizeText(value)
}

const tagsEqual = (left, right) => {
  return stableStringify(left.tagsList || normalizeTagList(left.tags)) === stableStringify(right.tagsList || normalizeTagList(right.tags))
}

const getBroadCategory = (category) => {
  const value = normalizeText(category).replace(/[·*]/g, '-')
  if (!value) return '饰品'
  if (value.includes('袜子')) return '袜子'
  if (value.includes('饰品')) return '饰品'
  if (value.includes('上装')) return '上装'
  if (value.includes('下装')) return '下装'
  return value
}

const stripLeadingZeros = (gameId) => {
  const value = normalizeText(gameId)
  return value.replace(/^0+(?=\d)/, '') || value
}

const createExactKey = (row) => [
  normalizeText(row.category),
  normalizeText(row.game_id),
  normalizeText(row.name),
].join('\u0001')

const createNormalizedKey = (row) => [
  getBroadCategory(row.category),
  stripLeadingZeros(row.game_id),
  normalizeText(row.name),
].join('\u0001')

const displayKey = (key) => key.split('\u0001').join(' | ')

const createClientReadOnly = ({ url, anonKey }) => createClient(url, anonKey, {
  auth: {
    persistSession: false,
    autoRefreshToken: false,
  },
})

const probeExistingColumns = async (supabase) => {
  const warnings = []
  const existingColumns = []

  for (const column of TARGET_COLUMNS) {
    const { error } = await supabase
      .from('clothes')
      .select(column)
      .limit(1)

    if (error) {
      if (column === 'updated_at') {
        warnings.push('clothes.updated_at does not exist; continuing without it')
        continue
      }
      throw new Error(`Required clothes column probe failed for ${column}: ${error.message}`)
    }

    existingColumns.push(column)
  }

  return { existingColumns, warnings }
}

const fetchClothesRows = async (supabase, columns) => {
  const rows = []
  let from = 0
  const selectColumns = columns.join(',')

  while (true) {
    const to = from + PAGE_SIZE - 1
    const { data, error } = await supabase
      .from('clothes')
      .select(selectColumns)
      .range(from, to)

    if (error) {
      throw new Error(`Failed to read public.clothes at range ${from}-${to}: ${error.message}`)
    }

    const page = data || []
    rows.push(...page)
    if (page.length < PAGE_SIZE) break
    from += PAGE_SIZE
  }

  return rows.map(normalizeDbRow)
}

const fetchSuitRows = async (supabase) => {
  const rows = []
  let from = 0

  while (true) {
    const to = from + PAGE_SIZE - 1
    const { data, error } = await supabase
      .from('suits')
      .select('id,name,source')
      .range(from, to)

    if (error) {
      throw new Error(`Failed to read public.suits at range ${from}-${to}: ${error.message}`)
    }

    const page = data || []
    rows.push(...page)
    if (page.length < PAGE_SIZE) break
    from += PAGE_SIZE
  }

  return rows.map((row) => ({
    id: normalizeText(row.id),
    name: normalizeText(row.name),
    source: normalizeText(row.source),
  }))
}

const normalizeDbRow = (row) => {
  const tagsList = normalizeTagList(row.tags)
  return {
    id: normalizeText(row.id),
    name: normalizeText(row.name),
    category: normalizeText(row.category),
    game_id: normalizeText(row.game_id),
    stars: normalizeText(row.stars),
    tags: formatTags(tagsList),
    tagsList,
    rawTags: row.tags,
    scores: normalizeScores(row.scores),
    suit_id: normalizeText(row.suit_id),
    temp_suit_name: normalizeText(row.temp_suit_name),
    created_at: normalizeText(row.created_at),
    updated_at: normalizeText(row.updated_at),
  }
}

const normalizeScores = (scores) => {
  const source = scores && typeof scores === 'object' && !Array.isArray(scores) ? scores : {}
  const normalized = {}
  for (const key of SCORE_KEYS) {
    const value = Number(source[key] ?? 0)
    normalized[key] = Number.isFinite(value) ? value : 0
  }
  return normalized
}

const stableStringify = (value) => {
  if (value === null || typeof value !== 'object') return JSON.stringify(value)
  if (Array.isArray(value)) return `[${value.map(stableStringify).join(',')}]`
  return `{${Object.keys(value).sort().map((key) => `${JSON.stringify(key)}:${stableStringify(value[key])}`).join(',')}}`
}

const valuesEqual = (left, right) => {
  if (left && typeof left === 'object') return stableStringify(left) === stableStringify(right)
  return normalizeText(left) === normalizeText(right)
}

const countBy = (rows, keyFn) => {
  const counts = {}
  for (const row of rows) {
    const key = keyFn(row)
    counts[key] = (counts[key] || 0) + 1
  }
  return counts
}

const groupBy = (rows, keyFn) => {
  const groups = new Map()
  for (const row of rows) {
    const key = keyFn(row)
    if (!groups.has(key)) groups.set(key, [])
    groups.get(key).push(row)
  }
  return groups
}

const findDuplicateKeys = (rows, keyFn) => [...groupBy(rows, keyFn).entries()]
  .filter(([, values]) => values.length > 1)
  .map(([key, values]) => ({
    key: displayKey(key),
    count: values.length,
    rows: values.map(sampleRow),
  }))

const sampleRow = (row) => ({
  id: row.id || undefined,
  name: row.name,
  category: row.category,
  broadCategory: getBroadCategory(row.category),
  game_id: row.game_id,
  normalizedGameId: stripLeadingZeros(row.game_id),
  stars: row.stars,
  scores: row.scores,
  tags: row.tags,
  source: row.source || undefined,
  suit: row.suit || undefined,
  version: row.version || undefined,
  setSource: row.setSource || undefined,
  isNew: row.isNew || undefined,
  suit_id: row.suit_id || undefined,
  temp_suit_name: row.temp_suit_name || undefined,
})

const analyzeDiff = ({ sourceRows, dbRows, keyFn, limitSamples }) => {
  const sourceGroups = groupBy(sourceRows, keyFn)
  const dbGroups = groupBy(dbRows, keyFn)
  const sourceDuplicateKeys = findDuplicateKeys(sourceRows, keyFn)
  const dbDuplicateKeys = findDuplicateKeys(dbRows, keyFn)
  const conflictKeySet = new Set([
    ...sourceDuplicateKeys.map((item) => item.key),
    ...dbDuplicateKeys.map((item) => item.key),
  ])

  const sourceOnly = []
  const dbOnly = []
  const changed = []

  for (const [key, sourceGroup] of sourceGroups.entries()) {
    const printableKey = displayKey(key)
    if (conflictKeySet.has(printableKey)) continue
    const dbGroup = dbGroups.get(key)
    if (!dbGroup) {
      sourceOnly.push({ key: printableKey, source: sampleRow(sourceGroup[0]) })
      continue
    }

    const diffs = compareWhitelistFields(sourceGroup[0], dbGroup[0])
    if (diffs.length > 0) {
      changed.push({
        key: printableKey,
        source: sampleRow(sourceGroup[0]),
        db: sampleRow(dbGroup[0]),
        fields: diffs,
      })
    }
  }

  for (const [key, dbGroup] of dbGroups.entries()) {
    const printableKey = displayKey(key)
    if (conflictKeySet.has(printableKey)) continue
    if (!sourceGroups.has(key)) {
      dbOnly.push({ key: printableKey, db: sampleRow(dbGroup[0]) })
    }
  }

  return {
    counts: {
      sourceOnly: sourceOnly.length,
      changed: changed.length,
      dbOnly: dbOnly.length,
      sourceDuplicateKeys: sourceDuplicateKeys.length,
      dbDuplicateKeys: dbDuplicateKeys.length,
      totalConflictKeys: sourceDuplicateKeys.length + dbDuplicateKeys.length,
    },
    samples: {
      sourceOnly: sourceOnly.slice(0, limitSamples),
      changed: changed.slice(0, limitSamples),
      dbOnly: dbOnly.slice(0, limitSamples),
    },
    all: {
      sourceOnly,
      changed,
      dbOnly,
    },
    conflicts: {
      sourceDuplicateKeys,
      dbDuplicateKeys,
    },
  }
}

const compareWhitelistFields = (source, db) => {
  const fields = []
  for (const field of ['name', 'stars', 'scores']) {
    const sourceValue = source[field]
    const dbValue = db[field]
    if (!valuesEqual(sourceValue, dbValue)) {
      fields.push({ field, diffType: 'semantic', source: sourceValue, db: dbValue })
    }
  }

  const tagsSemanticEqual = tagsEqual(source, db)
  const tagsRawEqual = formatRawTags(source.rawTags) === formatRawTags(db.rawTags)
  if (!tagsSemanticEqual) {
    fields.push({
      field: 'tags',
      diffType: 'semantic',
      source: source.tags,
      db: db.tags,
      sourceRaw: formatRawTags(source.rawTags),
      dbRaw: formatRawTags(db.rawTags),
    })
  } else if (!tagsRawEqual) {
    fields.push({
      field: 'tags',
      diffType: 'format-only',
      source: source.tags,
      db: db.tags,
      sourceRaw: formatRawTags(source.rawTags),
      dbRaw: formatRawTags(db.rawTags),
    })
  }

  return fields
}

const buildDbStats = (dbRows, columns) => {
  const exactDuplicates = findDuplicateKeys(dbRows, createExactKey)
  const normalizedDuplicates = findDuplicateKeys(dbRows, createNormalizedKey)

  return {
    rowCount: dbRows.length,
    categoryCounts: countBy(dbRows, (row) => row.category || '(blank)'),
    blankGameIdCount: dbRows.filter((row) => !row.game_id).length,
    exactDuplicateKeyCount: exactDuplicates.length,
    normalizedDuplicateKeyCount: normalizedDuplicates.length,
    exactDuplicateKeys: exactDuplicates,
    normalizedDuplicateKeys: normalizedDuplicates,
    actualColumns: columns,
  }
}

const countByObjectEntries = (entries) => {
  const counts = {}
  for (const entry of entries) {
    counts[entry] = (counts[entry] || 0) + 1
  }
  return counts
}

const topCounts = (counts, limit) => Object.entries(counts)
  .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0], 'zh-Hans-CN'))
  .slice(0, limit)
  .map(([name, count]) => ({ name, count }))

const getSemanticFields = (changedItem) => changedItem.fields
  .filter((field) => field.diffType !== 'format-only')
  .map((field) => field.field)

const hasTagsFormatOnly = (changedItem) => changedItem.fields
  .some((field) => field.field === 'tags' && field.diffType === 'format-only')

const hasTagsSemanticDiff = (changedItem) => changedItem.fields
  .some((field) => field.field === 'tags' && field.diffType === 'semantic')

const getFieldCombinationKey = (fields) => [...new Set(fields)].sort().join('+')

const buildChangedFieldDistribution = (changedRows) => {
  const distribution = {
    'name-only': 0,
    'stars-only': 0,
    'scores-only': 0,
    'tags-only semantic': 0,
    'tags-format-only': 0,
    mixed: 0,
    'scores+tags': 0,
    'name+tags': 0,
    'other combinations': {},
  }

  for (const item of changedRows) {
    const semanticFields = getSemanticFields(item)
    const combination = getFieldCombinationKey(semanticFields)
    const tagsFormatOnly = hasTagsFormatOnly(item)

    if (tagsFormatOnly && semanticFields.length === 0) {
      distribution['tags-format-only'] += 1
    } else if (combination === 'name') {
      distribution['name-only'] += 1
    } else if (combination === 'stars') {
      distribution['stars-only'] += 1
    } else if (combination === 'scores') {
      distribution['scores-only'] += 1
    } else if (combination === 'tags') {
      distribution['tags-only semantic'] += 1
    } else if (combination === 'scores+tags') {
      distribution['scores+tags'] += 1
      distribution.mixed += 1
    } else if (combination === 'name+tags') {
      distribution['name+tags'] += 1
      distribution.mixed += 1
    } else {
      const key = tagsFormatOnly ? `${combination || 'none'}+tags-format-only` : combination
      distribution['other combinations'][key] = (distribution['other combinations'][key] || 0) + 1
      if (semanticFields.length > 1 || tagsFormatOnly) distribution.mixed += 1
    }
  }

  return distribution
}

const classifyDbOnly = (item) => ({
  ...item,
  classification: 'custom/local-review-candidate',
  recommendation: 'keep for manual review in this read-only draft; do not delete automatically',
})

const normalizeSuitName = (value) => normalizeText(value)
  .normalize('NFKC')
  .replace(/\s+/g, '')

const buildSuitMappingReview = ({ sourceRows, dbRows, suitRows, limitSamples }) => {
  const sourceRowsWithSuit = sourceRows.filter((row) => row.suit)
  const sourceRowsWithoutSuit = sourceRows.filter((row) => !row.suit)
  const dbRowsWithSuitId = dbRows.filter((row) => row.suit_id)
  const dbRowsWithTempSuitName = dbRows.filter((row) => row.temp_suit_name)
  const sourceSuitNameCounts = countByObjectEntries(sourceRowsWithSuit.map((row) => row.suit))
  const sourceSuitNames = [...new Set(sourceRowsWithSuit.map((row) => row.suit))]
  const exactDbGroups = groupBy(suitRows, (row) => row.name)
  const normalizedDbGroups = groupBy(suitRows, (row) => normalizeSuitName(row.name))
  const exactMatches = []
  const normalizedReview = []
  const unmatched = []
  const ambiguous = []
  const suffixAliasMatches = []

  for (const sourceSuitName of sourceSuitNames) {
    const clothingCount = sourceSuitNameCounts[sourceSuitName] || 0
    const exactRows = exactDbGroups.get(sourceSuitName) || []
    if (exactRows.length === 1) {
      exactMatches.push({ sourceSuitName, clothingCount, suitId: exactRows[0].id })
      continue
    }
    if (exactRows.length > 1) {
      ambiguous.push({ sourceSuitName, clothingCount, reason: 'duplicate-exact-name', candidates: exactRows })
      continue
    }

    const normalizedRows = normalizedDbGroups.get(normalizeSuitName(sourceSuitName)) || []
    if (normalizedRows.length === 1) {
      normalizedReview.push({ sourceSuitName, clothingCount, candidate: normalizedRows[0] })
    } else if (normalizedRows.length > 1) {
      ambiguous.push({ sourceSuitName, clothingCount, reason: 'duplicate-normalized-name', candidates: normalizedRows })
    } else {
      const strippedName = sourceSuitName.endsWith('·套') ? sourceSuitName.slice(0, -2) : ''
      const strippedRows = strippedName ? exactDbGroups.get(strippedName) || [] : []
      if (strippedRows.length === 1) {
        suffixAliasMatches.push({
          sourceSuitName,
          clothingCount,
          matchedSuitName: strippedRows[0].name,
          suitId: strippedRows[0].id,
        })
      } else if (strippedRows.length > 1) {
        ambiguous.push({
          sourceSuitName,
          clothingCount,
          reason: 'duplicate-suffix-alias-name',
          candidates: strippedRows,
        })
      } else {
        unmatched.push({ sourceSuitName, clothingCount })
      }
    }
  }

  const uniqueSuitByName = new Map(exactMatches.map((item) => [item.sourceSuitName, item.suitId]))
  const suitNameById = new Map(suitRows.map((row) => [row.id, row.name]))
  const sourceGroups = groupBy(sourceRows, createNormalizedKey)
  const dbGroups = groupBy(dbRows, createNormalizedKey)
  const existingExact = []
  const existingMissingLink = []
  const existingMismatch = []
  const existingUnexpectedLink = []
  const existingUnresolvableSourceSuit = []

  for (const [key, sourceGroup] of sourceGroups.entries()) {
    const dbGroup = dbGroups.get(key)
    if (sourceGroup.length !== 1 || !dbGroup || dbGroup.length !== 1) continue
    const sourceRow = sourceGroup[0]
    const dbRow = dbGroup[0]
    const actualSuitName = suitNameById.get(dbRow.suit_id) || ''
    const item = {
      key: displayKey(key),
      clothesId: dbRow.id,
      sourceSuitName: sourceRow.suit || null,
      currentSuitId: dbRow.suit_id || null,
      currentSuitName: actualSuitName || null,
      candidateSuitId: sourceRow.suit ? uniqueSuitByName.get(sourceRow.suit) || null : null,
    }

    if (!sourceRow.suit) {
      if (dbRow.suit_id) existingUnexpectedLink.push(item)
    } else if (!uniqueSuitByName.has(sourceRow.suit)) {
      existingUnresolvableSourceSuit.push(item)
    } else if (!dbRow.suit_id) {
      existingMissingLink.push(item)
    } else if (actualSuitName === sourceRow.suit) {
      existingExact.push(item)
    } else {
      existingMismatch.push(item)
    }
  }

  return {
    sourceRowsWithSuitCount: sourceRowsWithSuit.length,
    sourceRowsWithoutSuitCount: sourceRowsWithoutSuit.length,
    dbRowsWithSuitIdCount: dbRowsWithSuitId.length,
    dbRowsWithTempSuitNameCount: dbRowsWithTempSuitName.length,
    dbSuitCount: suitRows.length,
    sourceUniqueSuitNameCount: sourceSuitNames.length,
    exactMatchCount: exactMatches.length,
    exactMatchClothingCount: exactMatches.reduce((sum, item) => sum + item.clothingCount, 0),
    normalizedReviewCount: normalizedReview.length,
    suffixAliasMatchCount: suffixAliasMatches.length,
    unmatchedCount: unmatched.length,
    ambiguousCount: ambiguous.length,
    exactMatches,
    normalizedReview,
    suffixAliasMatches,
    unmatched,
    ambiguous,
    existingClothes: {
      exactMatchCount: existingExact.length,
      missingLinkCount: existingMissingLink.length,
      mismatchCount: existingMismatch.length,
      unexpectedLinkCount: existingUnexpectedLink.length,
      unresolvableSourceSuitCount: existingUnresolvableSourceSuit.length,
      missingLinks: existingMissingLink,
      mismatches: existingMismatch,
      unexpectedLinks: existingUnexpectedLink,
      unresolvableSourceSuits: existingUnresolvableSourceSuit,
      samples: {
        exactMatches: existingExact.slice(0, limitSamples),
        missingLinks: existingMissingLink.slice(0, limitSamples),
        mismatches: existingMismatch.slice(0, limitSamples),
        unexpectedLinks: existingUnexpectedLink.slice(0, limitSamples),
        unresolvableSourceSuits: existingUnresolvableSourceSuit.slice(0, limitSamples),
      },
    },
    sourceSuitNameDistributionTop50: topCounts(sourceSuitNameCounts, 50),
    sampleSourceRowsWithSuit: sourceRowsWithSuit.slice(0, limitSamples).map(sampleRow),
    sampleDbRowsWithSuitFields: dbRows
      .filter((row) => row.suit_id || row.temp_suit_name)
      .slice(0, limitSamples)
      .map(sampleRow),
    requiresSeparateSuitMappingTask: true,
    note: 'Only unique exact-name matches are automatic candidates. Normalized, missing, or ambiguous names require review.',
  }
}

const buildAnalysis = ({ upstreamRows, dbRows, suitRows, normalized, limitSamples }) => {
  const normalizedSourceOnly = normalized.all.sourceOnly
  const normalizedChanged = normalized.all.changed
  const normalizedDbOnlyAll = normalized.all.dbOnly.map(classifyDbOnly)

  return {
    changedFieldDistribution: buildChangedFieldDistribution(normalizedChanged),
    tagsFormatOnlyCount: normalizedChanged.filter(hasTagsFormatOnly).length,
    tagsSemanticDiffCount: normalizedChanged.filter(hasTagsSemanticDiff).length,
    normalizedSourceOnlyCategoryCounts: countBy(normalizedSourceOnly, (item) => item.source.category || '(blank)'),
    normalizedSourceOnlyBroadCategoryCounts: countBy(normalizedSourceOnly, (item) => item.source.broadCategory || '(blank)'),
    normalizedSourceOnlyVersionCounts: countBy(normalizedSourceOnly, (item) => item.source.version || '(blank)'),
    normalizedSourceOnlySamples: normalizedSourceOnly.slice(0, limitSamples),
    normalizedDbOnlyAll,
    suitMappingReview: buildSuitMappingReview({ sourceRows: upstreamRows, dbRows, suitRows, limitSamples }),
  }
}

const groupCandidateUpdatesByField = (changedRows) => {
  const groups = {
    name: [],
    stars: [],
    scores: [],
    tagsSemantic: [],
    tagsFormatOnly: [],
    mixed: [],
  }

  for (const item of changedRows) {
    const semanticFields = getSemanticFields(item)
    const tagsFormatOnly = hasTagsFormatOnly(item)
    const semanticFieldSet = new Set(semanticFields)

    if (semanticFieldSet.has('name')) groups.name.push(item)
    if (semanticFieldSet.has('stars')) groups.stars.push(item)
    if (semanticFieldSet.has('scores')) groups.scores.push(item)
    if (semanticFieldSet.has('tags')) groups.tagsSemantic.push(item)
    if (tagsFormatOnly) groups.tagsFormatOnly.push(item)
    if (semanticFields.length > 1 || (tagsFormatOnly && semanticFields.length > 0)) groups.mixed.push(item)
  }

  return groups
}

const buildFinalizedSyncSetDraft = ({ normalized, analysis }) => {
  const normalizedChanged = normalized.all.changed
  const candidateUpdatesByField = groupCandidateUpdatesByField(normalizedChanged)
  const exactSuitIds = new Map(
    analysis.suitMappingReview.exactMatches.map((item) => [item.sourceSuitName, item.suitId])
  )
  const suffixAliasSuits = new Map(
    analysis.suitMappingReview.suffixAliasMatches.map((item) => [item.sourceSuitName, item])
  )
  const unmatchedSuitNames = new Set(
    analysis.suitMappingReview.unmatched.map((item) => item.sourceSuitName)
  )

  const candidateInserts = normalized.all.sourceOnly.map((item) => {
    const sourceSuitName = item.source.suit || ''
    let suitResolution = { type: 'none', suitId: null, sourceSuitName: null }
    if (exactSuitIds.has(sourceSuitName)) {
      suitResolution = {
        type: 'exact-existing',
        suitId: exactSuitIds.get(sourceSuitName),
        sourceSuitName,
      }
    } else if (suffixAliasSuits.has(sourceSuitName)) {
      const alias = suffixAliasSuits.get(sourceSuitName)
      suitResolution = {
        type: 'suffix-alias-existing',
        suitId: alias.suitId,
        sourceSuitName,
        matchedSuitName: alias.matchedSuitName,
      }
    } else if (unmatchedSuitNames.has(sourceSuitName)) {
      suitResolution = {
        type: 'missing-suit',
        suitId: null,
        sourceSuitName,
      }
    }

    return {
      ...item,
      draftAction: 'candidate-insert',
      suitResolution,
    }
  })

  return {
    draftOnly: true,
    notAnApplyPlan: true,
    noSqlGenerated: true,
    matchingKey: 'normalized: getBroadCategory(category) + stripLeadingZeros(game_id) + name',
    candidateInserts,
    candidateUpdatesByField,
    tagsReviewSet: [
      ...candidateUpdatesByField.tagsSemantic.map((item) => ({
        ...item,
        reviewType: 'tags-semantic-diff',
      })),
      ...candidateUpdatesByField.tagsFormatOnly.map((item) => ({
        ...item,
        reviewType: 'tags-format-only',
        recommendation: 'no content update needed unless storage format cleanup is separately approved',
      })),
    ],
    dbOnlyReviewSet: analysis.normalizedDbOnlyAll,
    suitMappingReviewSet: {
      requiresSeparateSuitMappingTask: true,
      exactMatches: analysis.suitMappingReview.exactMatches,
      normalizedReview: analysis.suitMappingReview.normalizedReview,
      suffixAliasMatches: analysis.suitMappingReview.suffixAliasMatches,
      unmatched: analysis.suitMappingReview.unmatched,
      ambiguous: analysis.suitMappingReview.ambiguous,
      existingClothes: analysis.suitMappingReview.existingClothes,
      sourceSuitNameDistributionTop50: analysis.suitMappingReview.sourceSuitNameDistributionTop50,
      sampleSourceRowsWithSuit: analysis.suitMappingReview.sampleSourceRowsWithSuit,
      sampleDbRowsWithSuitFields: analysis.suitMappingReview.sampleDbRowsWithSuitFields,
      recommendation: 'use unique exact-name matches as candidates; review normalized, missing, and ambiguous suit names before writing suit_id',
    },
  }
}

const buildReport = ({ upstream, dbRows, suitRows, columns, warnings, env, limitSamples }) => {
  const exact = analyzeDiff({
    sourceRows: upstream.rows,
    dbRows,
    keyFn: createExactKey,
    limitSamples,
  })
  const normalized = analyzeDiff({
    sourceRows: upstream.rows,
    dbRows,
    keyFn: createNormalizedKey,
    limitSamples,
  })
  const analysis = buildAnalysis({
    upstreamRows: upstream.rows,
    dbRows,
    suitRows,
    normalized,
    limitSamples,
  })
  const finalizedSyncSetDraft = buildFinalizedSyncSetDraft({
    normalized,
    analysis,
  })

  if (upstream.expandedCount !== EXPECTED_EXPANDED_COUNT) {
    warnings.push(`Upstream expanded count is ${upstream.expandedCount}, expected ${EXPECTED_EXPANDED_COUNT}`)
  }

  return {
    generatedAt: new Date().toISOString(),
    mode: 'dry-run read-only',
    environment: {
      target: env.target,
      projectRef: env.projectRef,
      productionReadOnlyConfirmed: env.productionReadOnlyConfirmed,
      productionRefBlocked: PROD_PROJECT_REF,
    },
    upstream: {
      url: upstream.url,
      fetchTime: upstream.fetchTime,
      sha256: upstream.sha256,
      wardrobeLastUpdated: upstream.wardrobeLastUpdated,
      rawCount: upstream.rawCount,
      expandedCount: upstream.expandedCount,
      expectedExpandedCount: EXPECTED_EXPANDED_COUNT,
      categoryCount: upstream.categories.length,
      categories: upstream.categories,
    },
    db: buildDbStats(dbRows, columns),
    warnings,
    policy: {
      sourceOfTruth: 'seal100x upstream is the clothing item sync source, not the database schema source.',
      dbSchemaSource: 'Nikki Calculator current public.clothes schema and confirmed product requirements.',
      comparedFieldsOnly: ['name', 'stars', 'scores', 'tags'],
      readOnlyFields: [...READ_ONLY_COLUMNS],
      sourceContextOnlyFields: SOURCE_CONTEXT_FIELDS,
    },
    exactKey: exact,
    normalizedKey: normalized,
    analysis,
    finalizedSyncSetDraft,
  }
}

const printSummary = (report, limitSamples) => {
  console.log('seal100x clothes diff dry-run audit')
  console.log('====================================')
  console.log(`Mode: ${report.mode}`)
  console.log(`Target: ${report.environment.target}`)
  console.log(`Project ref: ${report.environment.projectRef}`)
  console.log(`Production readonly confirmed: ${report.environment.productionReadOnlyConfirmed}`)
  console.log(`Upstream URL: ${report.upstream.url}`)
  console.log(`Upstream wardrobe_lastupd: ${report.upstream.wardrobeLastUpdated || '(unknown)'}`)
  console.log(`Upstream raw count: ${report.upstream.rawCount}`)
  console.log(`Upstream expanded count: ${report.upstream.expandedCount}`)
  console.log(`Upstream sha256: ${report.upstream.sha256}`)
  console.log(`${report.environment.target} clothes rows: ${report.db.rowCount}`)
  console.log(`clothes columns: ${report.db.actualColumns.join(', ')}`)
  console.log(`blank game_id rows: ${report.db.blankGameIdCount}`)
  console.log('')

  if (report.warnings.length > 0) {
    console.log('Warnings:')
    for (const warning of report.warnings) console.log(`- ${warning}`)
    console.log('')
  }

  console.log('DB category counts:')
  for (const [category, count] of Object.entries(report.db.categoryCounts).sort((a, b) => a[0].localeCompare(b[0], 'zh-Hans-CN'))) {
    console.log(`- ${category}: ${count}`)
  }
  console.log('')

  printDiffSummary('Exact key: category + game_id + name', report.exactKey)
  printDiffSummary('Normalized key: getBroadCategory(category) + stripLeadingZeros(game_id) + name', report.normalizedKey)

  printSamples(`Exact source-only samples (limit ${limitSamples})`, report.exactKey.samples.sourceOnly)
  printSamples(`Exact changed samples (limit ${limitSamples})`, report.exactKey.samples.changed)
  printSamples(`Exact DB-only samples (limit ${limitSamples})`, report.exactKey.samples.dbOnly)
  printConflictSummary('Exact key conflicts', report.exactKey.conflicts)

  printSamples(`Normalized source-only samples (limit ${limitSamples})`, report.normalizedKey.samples.sourceOnly)
  printSamples(`Normalized changed samples (limit ${limitSamples})`, report.normalizedKey.samples.changed)
  printSamples(`Normalized DB-only samples (limit ${limitSamples})`, report.normalizedKey.samples.dbOnly)
  printConflictSummary('Normalized key conflicts', report.normalizedKey.conflicts)

  printAnalysisSummary(report.analysis)

  console.log('Schema note:')
  console.log('- Upstream source/version/setSource/isNew are source context only, not DB field requirements.')
  console.log('- Upstream suit is source context only; DB suit boundary remains suit_id / temp_suit_name.')
  console.log('- finalizedSyncSetDraft is a read-only draft, not an apply plan; no SQL is generated.')
}

const printDiffSummary = (title, diff) => {
  console.log(title)
  console.log(`- source has, DB missing: ${diff.counts.sourceOnly}`)
  console.log(`- source has, DB has, compared fields differ: ${diff.counts.changed}`)
  console.log(`- DB has, source missing: ${diff.counts.dbOnly}`)
  console.log(`- source duplicate keys: ${diff.counts.sourceDuplicateKeys}`)
  console.log(`- DB duplicate keys: ${diff.counts.dbDuplicateKeys}`)
  console.log(`- total conflict keys: ${diff.counts.totalConflictKeys}`)
  console.log('')
}

const printSamples = (title, samples) => {
  console.log(title)
  if (samples.length === 0) {
    console.log('- none')
    console.log('')
    return
  }

  for (const [index, item] of samples.entries()) {
    console.log(`${index + 1}. ${item.key}`)
    if (item.source) console.log(`   source: ${formatSample(item.source)}`)
    if (item.db) console.log(`   db: ${formatSample(item.db)}`)
    if (item.fields) {
      console.log(`   differing fields: ${item.fields.map((field) => field.field).join(', ')}`)
    }
  }
  console.log('')
}

const printConflictSummary = (title, conflicts) => {
  console.log(title)
  if (conflicts.sourceDuplicateKeys.length === 0 && conflicts.dbDuplicateKeys.length === 0) {
    console.log('- none')
    console.log('')
    return
  }

  for (const item of conflicts.sourceDuplicateKeys) {
    console.log(`- source duplicate ${item.key}: ${item.count}`)
  }
  for (const item of conflicts.dbDuplicateKeys) {
    console.log(`- DB duplicate ${item.key}: ${item.count}`)
  }
  console.log('')
}

const printAnalysisSummary = (analysis) => {
  console.log('Finalized sync set draft analysis')
  console.log('Changed field distribution:')
  for (const [key, value] of Object.entries(analysis.changedFieldDistribution)) {
    if (key === 'other combinations') {
      console.log(`- ${key}: ${stableStringify(value)}`)
    } else {
      console.log(`- ${key}: ${value}`)
    }
  }
  console.log(`- tags format-only rows: ${analysis.tagsFormatOnlyCount}`)
  console.log(`- tags semantic diff rows: ${analysis.tagsSemanticDiffCount}`)
  console.log('')

  console.log('Normalized source-only broad category counts:')
  for (const [category, count] of Object.entries(analysis.normalizedSourceOnlyBroadCategoryCounts).sort((a, b) => a[0].localeCompare(b[0], 'zh-Hans-CN'))) {
    console.log(`- ${category}: ${count}`)
  }
  console.log('')

  console.log('Normalized DB-only all:')
  if (analysis.normalizedDbOnlyAll.length === 0) {
    console.log('- none')
  } else {
    for (const item of analysis.normalizedDbOnlyAll) {
      console.log(`- ${item.key}: id=${item.db.id || '(blank)'}; classification=${item.classification}`)
    }
  }
  console.log('')

  console.log('Suit mapping review:')
  console.log(`- source rows with suit: ${analysis.suitMappingReview.sourceRowsWithSuitCount}`)
  console.log(`- source rows without suit: ${analysis.suitMappingReview.sourceRowsWithoutSuitCount}`)
  console.log(`- DB rows with suit_id: ${analysis.suitMappingReview.dbRowsWithSuitIdCount}`)
  console.log(`- DB rows with temp_suit_name: ${analysis.suitMappingReview.dbRowsWithTempSuitNameCount}`)
  console.log(`- DB suits: ${analysis.suitMappingReview.dbSuitCount}`)
  console.log(`- source unique suit names: ${analysis.suitMappingReview.sourceUniqueSuitNameCount}`)
  console.log(`- unique exact-name matches: ${analysis.suitMappingReview.exactMatchCount} suits / ${analysis.suitMappingReview.exactMatchClothingCount} clothes`)
  console.log(`- normalized-name review: ${analysis.suitMappingReview.normalizedReviewCount}`)
  console.log(`- suffix-alias matches: ${analysis.suitMappingReview.suffixAliasMatchCount}`)
  console.log(`- unmatched suit names: ${analysis.suitMappingReview.unmatchedCount}`)
  console.log(`- ambiguous suit names: ${analysis.suitMappingReview.ambiguousCount}`)
  console.log(`- existing clothes with correct suit link: ${analysis.suitMappingReview.existingClothes.exactMatchCount}`)
  console.log(`- existing clothes missing suit link: ${analysis.suitMappingReview.existingClothes.missingLinkCount}`)
  console.log(`- existing clothes suit mismatch: ${analysis.suitMappingReview.existingClothes.mismatchCount}`)
  console.log(`- existing clothes unexpected suit link: ${analysis.suitMappingReview.existingClothes.unexpectedLinkCount}`)
  console.log(`- existing clothes with unresolved source suit: ${analysis.suitMappingReview.existingClothes.unresolvableSourceSuitCount}`)
  console.log('- requires separate suit mapping task: true')
  console.log('')
}

const formatSample = (item) => [
  item.id ? `id=${item.id}` : null,
  `name=${item.name}`,
  `category=${item.category}`,
  `game_id=${item.game_id}`,
  `stars=${item.stars}`,
  item.tags ? `tags=${item.tags}` : null,
  item.source ? `source=${item.source}` : null,
  item.version ? `version=${item.version}` : null,
].filter(Boolean).join('; ')

const writeJsonReport = (jsonPath, report) => {
  const absolutePath = assertSafeJsonPath(jsonPath)
  if (!absolutePath) return null
  mkdirSync(dirname(absolutePath), { recursive: true })
  writeFileSync(absolutePath, `${JSON.stringify(report, null, 2)}\n`, 'utf8')
  return absolutePath
}

const main = async () => {
  const args = parseArgs(process.argv.slice(2))
  const warnings = []

  // 先在未加载 .env 的状态下校验哈希并在隔离进程解析上游数据，再读取 Supabase 环境变量。
  const upstream = await parseUpstream(args)
  if (args.strictCount && upstream.expandedCount !== EXPECTED_EXPANDED_COUNT) {
    throw new Error(`Upstream expanded count ${upstream.expandedCount} does not match expected ${EXPECTED_EXPANDED_COUNT}`)
  }

  const env = getSupabaseEnv(args)
  const supabase = createClientReadOnly(env)

  const { existingColumns, warnings: columnWarnings } = await probeExistingColumns(supabase)
  warnings.push(...columnWarnings)
  const dbRows = await fetchClothesRows(supabase, existingColumns)
  const suitRows = await fetchSuitRows(supabase)
  const report = buildReport({
    upstream,
    dbRows,
    suitRows,
    columns: existingColumns,
    warnings,
    env,
    limitSamples: args.limitSamples,
  })

  printSummary(report, args.limitSamples)

  const jsonReportPath = writeJsonReport(args.jsonPath, report)
  if (jsonReportPath) {
    console.log(`JSON report written to: ${jsonReportPath}`)
  }
}

main().catch((error) => {
  console.error(`seal100x clothes diff dry-run failed: ${error.message}`)
  process.exit(1)
})
