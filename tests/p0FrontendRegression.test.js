import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const read = (relPath) => readFileSync(resolve(relPath), 'utf8')

test('P0-2 回归：SuitGallery 不再引用未定义 error 且使用 Set 计算已拥有部件', () => {
  const src = read('src/components/SuitGallery.vue')
  assert.equal(src.includes('if (error) throw error'), false)
  assert.equal(src.includes('const ownedSet = new Set(props.ownedIds)'), true)
  assert.equal(src.includes('reader.onerror'), true)
  assert.equal(src.includes('img.onerror'), true)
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
