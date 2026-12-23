import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const read = (relPath) => readFileSync(resolve(relPath), 'utf8')

test('P3 回归：合体图鉴已移除图像识别、支持套装与部件合体且使用 Set 计算已拥有', () => {
  const src = read('src/components/SuitGallery.vue')
  assert.equal(src.includes('if (error) throw error'), false)
  assert.equal(src.includes('recognizeImage'), false)
  assert.equal(src.includes('FileReader'), false)
  assert.equal(src.includes('new Set(props.ownedIds)'), true)
  assert.equal(src.includes("galleryMode = 'parts'"), true)
  assert.equal(src.includes('formatScoresForDisplay'), true)
})

test('P3 回归：录入衣柜已合并按名称/按短编号/按套装录入', () => {
  const src = read('src/components/ImportZone.vue')
  assert.equal(src.includes("importMode = 'suit'"), true)
  assert.equal(src.includes('handleSuitImport'), true)
  assert.equal(src.includes('submitSuitContribution'), true)
})

test('P0-2 回归：ClothesEntryForm 不再在模板内直接调用 setTimeout', () => {
  const src = read('src/components/ClothesEntryForm.vue')
  assert.equal(src.includes('@blur="setTimeout'), false)
  assert.equal(src.includes('@blur="handleSuitBlur"'), true)
})

test('P0-2 回归：App.vue 仅按用户 ID 变化同步衣柜，避免切页或刷新 Token 闪空', () => {
  const src = read('src/App.vue')
  assert.equal(src.includes('watch(() => currentUser.value?.id || null'), true)
  assert.equal(src.includes('userQuota'), false)
})

test('P0-2 回归：useAuth 在获取管理员能力失败时执行 fail-closed', () => {
  const src = read('src/composables/useAuth.js')
  assert.equal(src.includes('adminCapabilities.value = { ...EMPTY_ADMIN_CAPABILITIES }'), true)
  assert.equal(src.includes('Number(data?.role_level) === 2'), false)
})

test('P0-2 回归：CorrectionReviewBoard 支持 0.5 分值并展示证据图片', () => {
  const src = read('src/components/CorrectionReviewBoard.vue')
  assert.equal(src.includes('step="0.5"'), true)
  assert.equal(src.includes('createCorrectionEvidenceSignedUrl'), true)
  assert.equal(src.includes('游戏图鉴证据截图'), true)
})

test('P0-2 回归：MainView 为待核对大厅与个人中心绑定用户 key 隔离状态', () => {
  const src = read('src/views/MainView.vue')
  assert.match(src, /<UnifiedReviewHall[\s\S]*?:key="currentUser\?\.id \|\| 'guest'"/)
  assert.match(src, /<UserProfile[\s\S]*?:key="currentUser\?\.id \|\| 'guest'"/)
})

test('BUG-20261208-020 回归：未登录隐藏并禁用录入衣柜，补录校验与网络超时报错彻底分离', () => {
  const mainViewSrc = read('src/views/MainView.vue')
  const importZoneSrc = read('src/components/ImportZone.vue')
  const missingQueueSrc = read('src/components/MissingItemsQueue.vue')

  assert.equal(mainViewSrc.includes("WARDROBE_SUB_TABS.filter(sub => sub.key !== 'import')"), true)
  assert.equal(mainViewSrc.includes("v-else-if=\"currentTab === 'import' && currentUser\""), true)
  assert.equal(mainViewSrc.includes("@open-import=\"openCommunityEntry('import', true)\""), true)

  assert.equal(importZoneSrc.includes("if (!props.isLoggedIn) return alert('请先登录后再录入衣柜')"), true)
  assert.equal(importZoneSrc.includes(':isLoggedIn="props.isLoggedIn"'), true)

  assert.equal(missingQueueSrc.includes("sessionErr.code = 'AUTH_SESSION_MISSING'"), true)
  assert.equal(missingQueueSrc.includes("err.message.includes('校验失败')"), false)
  assert.equal(missingQueueSrc.includes("if (!props.isLoggedIn)"), true)
})
