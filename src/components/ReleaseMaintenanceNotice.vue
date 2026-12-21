<script setup>
import { computed, onMounted, onUnmounted, ref } from 'vue'

// 北京时间（UTC+8）2.0 版本停机升级维护窗口：2026-12-23 22:00 – 23:00
const MAINTENANCE_START_MS = new Date('2026-12-23T22:00:00+08:00').getTime()
const MAINTENANCE_WINDOW_TEXT = '12月23日 22:00 – 23:00'

// 2.0 新版实机演示抖音分享短链与完整口令
const DOUYIN_SHORT_URL = 'https://v.douyin.com/XgxkZvmMKx4/'
const DOUYIN_SHARE_TOKEN =
  '0.05 复制打开抖音，看看【我爱上班的作品】奇迹暖暖搭配器更新 # 奇迹暖暖 # 奇迹暖暖竞技... https://v.douyin.com/XgxkZvmMKx4/ 05/16 LjP:/ :8pm P@K.WZ'

const nowMs = ref(Date.now())
const isCollapsed = ref(false)
const copyState = ref('idle') // idle | copied | failed
let clockTimer = null
let copyResetTimer = null

// 到达维护开始时间后自动进入全屏维护公告页，直至新版部署替换解除
const isMaintenanceActive = computed(() => nowMs.value >= MAINTENANCE_START_MS)

const copyDouyinToken = async () => {
  try {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      await navigator.clipboard.writeText(DOUYIN_SHARE_TOKEN)
    } else {
      const textarea = document.createElement('textarea')
      textarea.value = DOUYIN_SHARE_TOKEN
      textarea.setAttribute('readonly', '')
      textarea.style.position = 'fixed'
      textarea.style.opacity = '0'
      document.body.appendChild(textarea)
      textarea.select()
      const ok = document.execCommand('copy')
      document.body.removeChild(textarea)
      if (!ok) throw new Error('execCommand copy failed')
    }
    copyState.value = 'copied'
  } catch {
    copyState.value = 'failed'
  }
  if (copyResetTimer) clearTimeout(copyResetTimer)
  copyResetTimer = setTimeout(() => {
    copyState.value = 'idle'
  }, 3200)
}

const handleReload = () => {
  window.location.reload()
}

onMounted(() => {
  // 每 15 秒刷新时钟，页面常开也能到点无感切入维护页
  clockTimer = setInterval(() => {
    nowMs.value = Date.now()
  }, 15000)
})

onUnmounted(() => {
  if (clockTimer) clearInterval(clockTimer)
  if (copyResetTimer) clearTimeout(copyResetTimer)
})
</script>

<template>
  <!-- 维护期：2026-12-23 22:00 起自动切换为全屏升级维护公告页 -->
  <div
    v-if="isMaintenanceActive"
    class="maintenance-overlay"
    role="dialog"
    aria-modal="true"
    aria-labelledby="maintenance-title"
  >
    <div class="maintenance-card">
      <div class="maintenance-badge">🛠️ 2.0 版本升级维护中</div>
      <h1 id="maintenance-title" class="maintenance-title">奇暖极速搭配器正在升级</h1>
      <p class="maintenance-subtitle">全新 2.0 移动端单屏架构与极简社区评审即将上线</p>

      <div class="maintenance-time-box">
        <span class="time-label">预计维护时间（北京时间）</span>
        <strong class="time-value">{{ MAINTENANCE_WINDOW_TEXT }}</strong>
      </div>

      <p class="maintenance-promise">
        🛡️ 老玩家云端衣柜、正式图鉴与历史贡献 <strong>100% 完整保留</strong>，请勿担心！<br />
        维护完成后刷新页面即可自动进入 2.0 新版（如提前完成将提前开放）。
      </p>

      <div class="maintenance-actions">
        <a
          :href="DOUYIN_SHORT_URL"
          target="_blank"
          rel="noopener noreferrer"
          class="notice-btn notice-btn--primary"
        >
          🎬 趁维护看 2.0 演示视频（抖音）
        </a>
        <button type="button" class="notice-btn notice-btn--secondary" @click="copyDouyinToken">
          {{ copyState === 'copied' ? '✅ 已复制，打开抖音即可观看' : '📋 复制抖音口令' }}
        </button>
        <button type="button" class="notice-btn notice-btn--ghost" @click="handleReload">
          🔄 刷新检查是否已恢复
        </button>
      </div>

      <p v-if="copyState === 'failed'" class="copy-fallback-tip">
        当前浏览器不支持自动复制，请长按复制上方链接或手动在抖音搜索「我爱上班」观看。
      </p>
    </div>
  </div>

  <!-- 预热期：顶部常驻粉紫流光升级预告横幅（可折叠收起，不影响正常使用） -->
  <aside v-else class="prelaunch-banner" aria-label="2.0 版本升级预告公告">
    <div class="banner-inner">
      <div class="banner-top-row">
        <div class="banner-headline">
          <span class="banner-pill">2.0 升级预告</span>
          <span class="banner-text">
            网站将于 <strong>{{ MAINTENANCE_WINDOW_TEXT }}</strong> 进行新版升级维护（预计 1 小时），2.0 版本全新上线！
          </span>
        </div>
        <button
          type="button"
          class="banner-toggle"
          :aria-expanded="!isCollapsed"
          @click="isCollapsed = !isCollapsed"
        >
          {{ isCollapsed ? '展开详情 ▾' : '收起 ▴' }}
        </button>
      </div>

      <div v-if="!isCollapsed" class="banner-detail-row">
        <span class="banner-subtext">
          🛡️ 老衣柜与历史图鉴 100% 完整保留；维护前请暂缓提交新图鉴。
        </span>
        <div class="banner-actions">
          <a
            :href="DOUYIN_SHORT_URL"
            target="_blank"
            rel="noopener noreferrer"
            class="notice-btn notice-btn--primary notice-btn--sm"
          >
            🎬 观看 2.0 演示视频
          </a>
          <button
            type="button"
            class="notice-btn notice-btn--secondary notice-btn--sm"
            @click="copyDouyinToken"
          >
            {{ copyState === 'copied' ? '✅ 已复制，去抖音打开' : '📋 复制抖音口令' }}
          </button>
        </div>
      </div>

      <p v-if="!isCollapsed && copyState === 'failed'" class="banner-copy-error">
        复制失败，请直接点击左侧按钮打开抖音观看。
      </p>
    </div>
  </aside>
</template>

<style scoped>
.prelaunch-banner {
  position: sticky;
  top: 0;
  z-index: 1200;
  width: 100%;
  background: linear-gradient(135deg, #fff1f7 0%, #f5f3ff 55%, #fdf2f8 100%);
  border-bottom: 1.5px solid rgba(236, 72, 153, 0.28);
  box-shadow: 0 6px 20px rgba(219, 39, 119, 0.08);
  box-sizing: border-box;
}

.banner-inner {
  max-width: 760px;
  margin: 0 auto;
  padding: 10px 14px;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.banner-top-row {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
}

.banner-headline {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px 8px;
  font-size: 13px;
  line-height: 1.5;
  color: #334155;
}

.banner-pill {
  flex-shrink: 0;
  padding: 2px 9px;
  border-radius: 999px;
  background: linear-gradient(135deg, #ec4899, #8b5cf6);
  color: #ffffff;
  font-size: 11px;
  font-weight: 800;
  letter-spacing: 0.02em;
}

.banner-text strong {
  color: #be185d;
  font-weight: 800;
}

.banner-toggle {
  flex-shrink: 0;
  padding: 3px 9px;
  border-radius: 999px;
  border: 1px solid rgba(219, 39, 119, 0.28);
  background: rgba(255, 255, 255, 0.85);
  color: #9d174d;
  font-size: 11.5px;
  font-weight: 700;
  cursor: pointer;
  white-space: nowrap;
}

.banner-detail-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px 12px;
  padding-top: 6px;
  border-top: 1px dashed rgba(236, 72, 153, 0.22);
}

.banner-subtext {
  font-size: 12px;
  color: #475569;
  line-height: 1.45;
}

.banner-actions {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}

.banner-copy-error {
  margin: 0;
  font-size: 11.5px;
  color: #be123c;
}

.notice-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  padding: 10px 16px;
  border-radius: 999px;
  font-size: 13.5px;
  font-weight: 800;
  text-decoration: none;
  border: none;
  cursor: pointer;
  transition: transform 0.15s ease, box-shadow 0.15s ease, opacity 0.15s ease;
  box-sizing: border-box;
}

.notice-btn:active {
  transform: scale(0.98);
}

.notice-btn--sm {
  padding: 5px 12px;
  font-size: 12px;
}

.notice-btn--primary {
  background: linear-gradient(135deg, #ec4899, #8b5cf6);
  color: #ffffff;
  box-shadow: 0 4px 12px rgba(236, 72, 153, 0.25);
}

.notice-btn--secondary {
  background: #ffffff;
  color: #be185d;
  border: 1.5px solid rgba(236, 72, 153, 0.35);
}

.notice-btn--ghost {
  background: #f1f5f9;
  color: #475569;
  border: 1px solid #e2e8f0;
}

/* 全屏维护公告页 */
.maintenance-overlay {
  position: fixed;
  inset: 0;
  z-index: 99999;
  background: linear-gradient(160deg, #fff7fb 0%, #f5f3ff 50%, #eff6ff 100%);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 20px;
  box-sizing: border-box;
  overflow-y: auto;
}

.maintenance-card {
  width: 100%;
  max-width: 460px;
  background: rgba(255, 255, 255, 0.96);
  border: 2px solid rgba(236, 72, 153, 0.32);
  border-radius: 26px;
  padding: 28px 22px;
  box-shadow: 0 20px 50px rgba(219, 39, 119, 0.14);
  text-align: center;
  box-sizing: border-box;
}

.maintenance-badge {
  display: inline-block;
  padding: 5px 14px;
  border-radius: 999px;
  background: linear-gradient(135deg, #ec4899, #8b5cf6);
  color: #ffffff;
  font-size: 12.5px;
  font-weight: 800;
  margin-bottom: 14px;
}

.maintenance-title {
  margin: 0 0 6px;
  font-size: 24px;
  font-weight: 900;
  color: #0f172a;
}

.maintenance-subtitle {
  margin: 0 0 18px;
  font-size: 13.5px;
  color: #64748b;
}

.maintenance-time-box {
  background: linear-gradient(135deg, #fdf2f8, #f5f3ff);
  border: 1.5px solid rgba(219, 39, 119, 0.28);
  border-radius: 16px;
  padding: 14px 12px;
  margin-bottom: 16px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.time-label {
  font-size: 12px;
  font-weight: 700;
  color: #64748b;
}

.time-value {
  font-size: 22px;
  font-weight: 900;
  color: #be185d;
}

.maintenance-promise {
  margin: 0 0 20px;
  font-size: 13px;
  line-height: 1.65;
  color: #334155;
}

.maintenance-actions {
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.maintenance-actions .notice-btn {
  width: 100%;
}

.copy-fallback-tip {
  margin: 12px 0 0;
  font-size: 12px;
  color: #be123c;
  line-height: 1.5;
}

@media (max-width: 600px) {
  .banner-inner {
    padding: 9px 12px;
  }
  .banner-headline {
    font-size: 12.5px;
  }
  .banner-actions {
    width: 100%;
  }
  .banner-actions .notice-btn--sm {
    flex: 1;
  }
}
</style>
