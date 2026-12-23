<script setup>
import { computed, ref, watch } from 'vue'
import { supabase } from '@/api/supabase'

const props = defineProps(['user', 'profile'])
// 🌟 新增抛出 'open-profile' 事件
const emit = defineEmits(['open-login', 'open-profile', 'signed-out'])

const displayName = computed(() => props.profile?.username || props.user?.email || '个人中心')
const isSigningOut = ref(false)
const authNotice = ref('')

watch(() => props.user?.id, (userId, previousUserId) => {
  if (userId && userId !== previousUserId) authNotice.value = ''
})

const withLogoutTimeout = promise => new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(new Error('退出请求等待时间过长')), 15000)
  Promise.resolve(promise).then(
    value => {
      clearTimeout(timer)
      resolve(value)
    },
    error => {
      clearTimeout(timer)
      reject(error)
    }
  )
})

const handleLogout = async () => {
  if (isSigningOut.value) return
  isSigningOut.value = true
  authNotice.value = ''
  try {
    const { error } = await withLogoutTimeout(supabase.auth.signOut())
    if (error) throw error
    authNotice.value = '已安全退出。'
    emit('signed-out')
  } catch (err) {
    const { data } = await withLogoutTimeout(supabase.auth.getSession()).catch(() => ({ data: null }))
    if (!data?.session) {
      authNotice.value = '已安全退出。'
      emit('signed-out')
    } else {
      authNotice.value = `${err?.message || '退出失败'}，请稍后重试。`
    }
  } finally {
    isSigningOut.value = false
  }
}
</script>

<template>
  <div class="auth-bar">
    <div v-if="user" class="user-info">
      <span class="user-email" @click="$emit('open-profile')" title="进入个人中心">
        {{ displayName }}
      </span>
      <button class="btn-tiny btn-profile" @click="$emit('open-profile')">✨ 个人中心</button>
      
      <button class="btn-tiny btn-logout" :disabled="isSigningOut" @click="handleLogout">{{ isSigningOut ? '退出中…' : '登出' }}</button>
    </div>
    <button v-else class="btn-login" @click="$emit('open-login')">登录</button>
    <span v-if="authNotice" class="auth-notice" role="status">{{ authNotice }}</span>
  </div>
</template>

<style scoped>
.auth-bar { display: flex; justify-content: flex-end; align-items: center; flex-wrap: wrap; gap: 6px; }
.user-info { font-size: 13px; color: var(--nk-text-strong, #3b3340); display: flex; align-items: center; gap: 6px; }

.btn-profile { background: var(--nk-primary-soft, #fdf2f8); color: var(--nk-primary, #db2777); border-radius: 999px; padding: 4px 10px; cursor: pointer; border: 1px solid var(--nk-border-pink, #fbcfe8); font-weight: bold; transition: all 0.2s; }
.btn-profile:hover { background: #fbcfe8; }
.user-email { cursor: pointer; font-weight: bold; max-width: 110px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; transition: color 0.2s; padding: 2px 4px; border-radius: 4px; }
.user-email:hover { color: var(--nk-primary, #db2777); background: var(--nk-primary-soft, #fdf2f8); }

.btn-login { background: var(--nk-gradient, linear-gradient(135deg, #f472b6, #d946ef)); color: #fff; border: 0; min-height: 34px; padding: 6px 18px; font-size: 13px; font-weight: 800; border-radius: 999px; cursor: pointer; white-space: nowrap; box-shadow: var(--nk-shadow-soft); transition: transform 0.15s var(--nk-ease, ease); }
.btn-login:active, .btn-logout:active, .btn-profile:active { transform: scale(0.95); }
.btn-logout { background: var(--nk-lilac-50, #f9f6ff); color: var(--nk-text-soft, #8a8091); border-radius: 999px; min-height: 30px; padding: 4px 12px; cursor: pointer; border: 1px solid var(--nk-lilac-100, #efe8fd); font-weight: bold; transition: all 0.2s; }
.btn-logout:hover { background: var(--nk-lilac-100, #efe8fd); color: var(--nk-accent, #7c3aed); }
.btn-logout:disabled { opacity: 0.6; cursor: wait; }
.auth-notice { color: #64748b; font-size: 11px; font-weight: 700; }
.btn-tiny { font-size: 12px; cursor: pointer; }

@media (max-width: 767px) {
  .btn-profile { display: none; }
  .auth-bar { position: relative; flex-wrap: nowrap; }
  .user-info { flex-wrap: nowrap; min-width: 0; }
  .user-email { max-width: 96px; min-height: 34px; display: inline-flex; align-items: center; }
  .btn-login, .btn-logout { min-height: 34px; white-space: nowrap; }
  .auth-notice {
    position: absolute; right: 0; top: calc(100% + 4px); z-index: 20;
    background: rgba(255, 255, 255, 0.96); border: 1px solid var(--nk-line, #f3e6ee);
    border-radius: 8px; padding: 3px 8px; white-space: nowrap; box-shadow: 0 4px 12px rgba(0, 0, 0, 0.08);
    pointer-events: none;
  }
}
</style>
