export const MAIN_TAB_STORAGE_KEY = 'nikki-calculator:main-tab'
export const DEFAULT_MAIN_TAB = 'calculator'

export const PRIMARY_NAV_ITEMS = [
  { key: 'calculator', label: '搭配', icon: '✨', defaultTab: 'calculator' },
  { key: 'wardrobe', label: '衣柜', icon: '👗', defaultTab: 'wardrobe' },
  { key: 'community', label: '社区', icon: '🤝', defaultTab: 'community' },
  { key: 'me', label: '我的', icon: '👤', defaultTab: 'me' }
]

export const WARDROBE_SUB_TABS = [
  { key: 'wardrobe', label: '我的衣柜' },
  { key: 'import', label: '录入衣柜' },
  { key: 'suits', label: '图鉴' }
]

export const COMMUNITY_SUB_TABS = new Set(['jury', 'corrections', 'leaderboard', 'contributors', 'suggestions'])
export const ME_SUB_TABS = new Set(['profile', 'about', 'donate'])
const WARDROBE_TAB_SET = new Set(['wardrobe', 'import', 'suits'])

const MAIN_TABS = new Set([
  'calculator',
  'import',
  'wardrobe',
  'suits',
  'community',
  'contributors',
  'suggestions',
  'leaderboard',
  'corrections',
  'jury',
  'me',
  'profile',
  'about',
  'donate'
])

const AUTH_REQUIRED_TABS = new Set(['import', 'leaderboard', 'corrections', 'jury', 'profile'])

export const normalizeMainTab = (tab) => (
  MAIN_TABS.has(tab) ? tab : DEFAULT_MAIN_TAB
)

export const getPrimaryNavKey = (tab) => {
  const normalizedTab = normalizeMainTab(tab)
  if (WARDROBE_TAB_SET.has(normalizedTab)) return 'wardrobe'
  if (normalizedTab === 'community' || COMMUNITY_SUB_TABS.has(normalizedTab)) return 'community'
  if (normalizedTab === 'me' || ME_SUB_TABS.has(normalizedTab)) return 'me'
  return 'calculator'
}

export const normalizeMainTabForSession = (tab, isLoggedIn, isAuthInitialized = true) => {
  const normalizedTab = normalizeMainTab(tab)
  if (!isAuthInitialized) return normalizedTab
  return !isLoggedIn && AUTH_REQUIRED_TABS.has(normalizedTab)
    ? DEFAULT_MAIN_TAB
    : normalizedTab
}

export const readMainTab = (storage) => {
  try {
    const targetStorage = storage ?? globalThis.localStorage
    return normalizeMainTab(targetStorage?.getItem(MAIN_TAB_STORAGE_KEY))
  } catch {
    return DEFAULT_MAIN_TAB
  }
}

export const writeMainTab = (tab, storage) => {
  const normalizedTab = normalizeMainTab(tab)

  try {
    const targetStorage = storage ?? globalThis.localStorage
    targetStorage?.setItem(MAIN_TAB_STORAGE_KEY, normalizedTab)
  } catch {
    // 浏览器禁用本地存储时仍允许正常切换页面。
  }

  return normalizedTab
}
