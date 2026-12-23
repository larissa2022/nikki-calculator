import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import test from 'node:test'

import {
  DEFAULT_MAIN_TAB,
  MAIN_TAB_STORAGE_KEY,
  getPrimaryNavKey,
  normalizeMainTabForSession,
  readMainTab,
  writeMainTab
} from '../src/utils/navigationState.js'

const donationSupportText = readFileSync(new URL('../src/components/DonationSupport.vue', import.meta.url), 'utf8')
const momoWidgetText = readFileSync(new URL('../src/components/MomoDonateWidget.vue', import.meta.url), 'utf8')
const mainViewText = readFileSync(new URL('../src/views/MainView.vue', import.meta.url), 'utf8')
const decisionsText = readFileSync(new URL('../docs/ai/DECISIONS.md', import.meta.url), 'utf8')

const createStorage = (initialValue = null) => {
  let value = initialValue
  return {
    getItem: (key) => key === MAIN_TAB_STORAGE_KEY ? value : null,
    setItem: (key, nextValue) => {
      if (key === MAIN_TAB_STORAGE_KEY) value = nextValue
    }
  }
}

test('刷新后恢复每个合法的主页面位置', () => {
  const storage = createStorage()

  for (const tab of ['calculator', 'import', 'wardrobe', 'suits', 'contributors', 'suggestions', 'leaderboard', 'corrections', 'jury', 'profile', 'about', 'donate']) {
    assert.equal(writeMainTab(tab, storage), tab)
    assert.equal(readMainTab(storage), tab)
  }
})

test('非法或过期的页面缓存回退到首页', () => {
  assert.equal(readMainTab(createStorage('unknown-tab')), DEFAULT_MAIN_TAB)
})

test('本地存储不可用时页面切换仍然可用', () => {
  const blockedStorage = {
    getItem: () => { throw new Error('blocked') },
    setItem: () => { throw new Error('blocked') }
  }

  assert.equal(readMainTab(blockedStorage), DEFAULT_MAIN_TAB)
  assert.equal(writeMainTab('suits', blockedStorage), 'suits')
})

test('退出登录或未登录重进时受限页面回退到首页', () => {
  assert.equal(normalizeMainTabForSession('jury', false, false), 'jury')
  assert.equal(normalizeMainTabForSession('import', false, false), 'import')
  assert.equal(normalizeMainTabForSession('import', false), DEFAULT_MAIN_TAB)
  assert.equal(normalizeMainTabForSession('import', true), 'import')
  assert.equal(normalizeMainTabForSession('jury', false), DEFAULT_MAIN_TAB)
  assert.equal(normalizeMainTabForSession('leaderboard', false), DEFAULT_MAIN_TAB)
  assert.equal(normalizeMainTabForSession('corrections', false), DEFAULT_MAIN_TAB)
  assert.equal(normalizeMainTabForSession('profile', false), DEFAULT_MAIN_TAB)
  assert.equal(normalizeMainTabForSession('jury', true), 'jury')
  assert.equal(normalizeMainTabForSession('wardrobe', false), 'wardrobe')
})

test('关于项目和打赏支持允许未登录访问', () => {
  assert.equal(normalizeMainTabForSession('about', false), 'about')
  assert.equal(normalizeMainTabForSession('donate', false), 'donate')
  assert.equal(normalizeMainTabForSession('suggestions', false), 'suggestions')
  assert.equal(normalizeMainTabForSession('community', false), 'community')
  assert.equal(normalizeMainTabForSession('me', false), 'me')
})

test('4 主 Tab 归属映射覆盖全部子页面', () => {
  assert.equal(getPrimaryNavKey('calculator'), 'calculator')
  assert.equal(getPrimaryNavKey('wardrobe'), 'wardrobe')
  assert.equal(getPrimaryNavKey('import'), 'wardrobe')
  assert.equal(getPrimaryNavKey('suits'), 'wardrobe')
  assert.equal(getPrimaryNavKey('community'), 'community')
  assert.equal(getPrimaryNavKey('jury'), 'community')
  assert.equal(getPrimaryNavKey('corrections'), 'community')
  assert.equal(getPrimaryNavKey('leaderboard'), 'community')
  assert.equal(getPrimaryNavKey('contributors'), 'community')
  assert.equal(getPrimaryNavKey('suggestions'), 'community')
  assert.equal(getPrimaryNavKey('me'), 'me')
  assert.equal(getPrimaryNavKey('profile'), 'me')
  assert.equal(getPrimaryNavKey('about'), 'me')
  assert.equal(getPrimaryNavKey('donate'), 'me')
})

test('打赏页使用裁切二维码且不提供 GitHub 跳转', () => {
  assert.match(donationSupportText, /\/donation\/wechat-qr\.png/u)
  assert.match(donationSupportText, /\/donation\/alipay-qr\.png/u)
  assert.doesNotMatch(donationSupportText, /GitHub Issues|github\.com\/.*\/issues/iu)
  assert.doesNotMatch(donationSupportText, /付款异常如何处理|网站不接收支付回调/u)
})

test('边缘小猫打赏挂件与统一精简投喂文案回归检查', () => {
  const unifiedCopy = '项目将继续免费开放 · 用爱发电制作不易，有余力的话欢迎投喂支持喵 ♥'
  assert.equal(existsSync(new URL('../public/donation/kitten-edge-wave.webp', import.meta.url)), true)
  assert.equal(existsSync(new URL('../public/donation/kitten-curled-ball.webp', import.meta.url)), true)
  assert.equal(existsSync(new URL('../public/donation/kitten-popup-fish.webp', import.meta.url)), true)

  assert.match(momoWidgetText, /<Teleport to="body">/u)
  assert.match(momoWidgetText, /z-index:\s*1200;/u)
  assert.match(momoWidgetText, /\/donation\/kitten-edge-wave\.webp/u)
  assert.match(momoWidgetText, /\/donation\/kitten-curled-ball\.webp/u)
  assert.match(momoWidgetText, /\/donation\/kitten-popup-fish\.webp/u)
  assert.match(momoWidgetText, /喂口五花肉喵~/u)
  assert.match(momoWidgetText, /localStorage/u)

  assert.match(mainViewText, /<MomoDonateWidget :hidden="currentTab === 'donate'" :avoid-bottom-dock="currentTab === 'jury'" \/>/u)
  assert.match(mainViewText, /用爱发电 · 随心支持/u)
  assert.doesNotMatch(mainViewText, /支持服务器与维护/u)

  assert.equal(momoWidgetText.includes(unifiedCopy), true)
  assert.equal(donationSupportText.includes(unifiedCopy), true)
  assert.equal(decisionsText.includes(unifiedCopy), true)

  for (const text of [momoWidgetText, donationSupportText]) {
    assert.doesNotMatch(text, /服务器、域名、存储/u)
  }
})
