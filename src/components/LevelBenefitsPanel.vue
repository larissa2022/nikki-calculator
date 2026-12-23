<script setup>
import { useMobileViewport } from '../composables/useMobileViewport'

const { isMobile } = useMobileViewport()
defineProps({
  benefits: { type: Object, required: true }
})

const sourceLabels = {
  clothing_contribution: '新部件入库 / 补空白',
  suit_contribution: '新套装入库',
  correction_request: '图鉴纠错通过',
  review_check: '参与核对通过',
  admin_review: '管理员快速审核',
  re_review_candidate: '历史重审修正',
  jury_vote: '历史陪审投票',
  level_bonus: '历史等级奖励',
  reversal: '历史积分扣回'
}

const formatDate = value => {
  if (!value) return '时间未知'
  const date = new Date(value)
  return Number.isNaN(date.getTime())
    ? '时间未知'
    : new Intl.DateTimeFormat('zh-CN', { dateStyle: 'medium', timeStyle: 'short' }).format(date)
}
</script>

<template>
  <section class="benefits-panel" aria-labelledby="level-benefits-title">
    <header>
      <div>
        <p>社区积分与荣誉</p>
        <h4 id="level-benefits-title">当前荣誉等级 Lv{{ benefits.level }}</h4>
      </div>
      <span>全员一人一票 · 等级仅作个人徽章与贡献署名展示</span>
    </header>

    <div class="benefit-grid">
      <article><small>新部件 / 新套装</small><strong>通过 +10 分</strong></article>
      <article><small>补空白 / 纠错</small><strong>通过 +5 分</strong></article>
      <article><small>核对 / 管理审核</small><strong>每次 +2 分</strong></article>
      <article><small>月度社区管理员</small><strong>上月积分前 5</strong></article>
    </div>

    <details v-if="benefits.pointsEntries" :open="!isMobile">
      <summary>本人积分明细（最近 {{ benefits.pointsEntries.length }} 条）</summary>
      <p v-if="benefits.pointsEntries.length === 0" class="empty">暂无积分流水。</p>
      <ul v-else class="activity-list">
        <li v-for="(entry, index) in benefits.pointsEntries" :key="`${entry.occurred_at}-${index}`">
          <span>{{ sourceLabels[entry.source_type] || '积分事件' }}</span>
          <time>{{ formatDate(entry.occurred_at) }}</time>
          <strong :class="{ negative: Number(entry.delta) < 0 }">{{ Number(entry.delta) > 0 ? '+' : '' }}{{ entry.delta }}</strong>
        </li>
      </ul>
    </details>

    <details v-if="benefits.contributions">
      <summary>本人贡献记录（最近 {{ benefits.contributions.length }} 条）</summary>
      <p v-if="benefits.contributions.length === 0" class="empty">暂无有效贡献记录。</p>
      <ul v-else class="activity-list">
        <li v-for="(entry, index) in benefits.contributions" :key="`${entry.contributed_at}-${index}`">
          <span>{{ entry.clothes_name }} · {{ entry.category || '未分类' }}</span>
          <time>{{ formatDate(entry.contributed_at) }}</time>
          <strong>#{{ entry.contribution_rank || '-' }}</strong>
        </li>
      </ul>
    </details>
  </section>
</template>

<style scoped>
.benefits-panel { margin-top: 22px; padding: 18px; border: 1px solid #dbeafe; border-radius: 18px; background: linear-gradient(135deg, #eff6ff, #faf5ff); }
header { display: flex; align-items: flex-end; justify-content: space-between; gap: 16px; }
header p { margin: 0 0 3px; color: #4f46e5; font-size: 10px; font-weight: 900; letter-spacing: .08em; }
header h4 { margin: 0; color: #1e293b; font-size: 17px; font-weight: 900; }
header > span { color: #64748b; font-size: 10px; font-weight: 700; text-align: right; }
.benefit-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 8px; margin-top: 14px; }
.benefit-grid article { padding: 11px; border: 1px solid rgba(199, 210, 254, .8); border-radius: 12px; background: rgba(255,255,255,.84); }
.benefit-grid small, .benefit-grid strong { display: block; }
.benefit-grid small { color: #64748b; font-size: 9px; font-weight: 800; }
.benefit-grid strong { margin-top: 4px; color: #4338ca; font-size: 12px; font-weight: 900; }
details { margin-top: 10px; padding: 10px 12px; border: 1px solid #e2e8f0; border-radius: 12px; background: rgba(255,255,255,.82); }
summary { color: #334155; font-size: 11px; font-weight: 900; cursor: pointer; }
.activity-list { display: grid; gap: 6px; margin: 10px 0 0; padding: 0; list-style: none; }
.activity-list li { display: grid; grid-template-columns: minmax(0,1fr) auto auto; align-items: center; gap: 8px; padding: 7px 9px; border-radius: 8px; background: #f8fafc; color: #475569; font-size: 10px; }
.activity-list time { color: #94a3b8; }
.activity-list strong { color: #4f46e5; }
.activity-list strong.negative { color: #e11d48; }
.empty { margin: 9px 0 0; color: #94a3b8; font-size: 10px; font-weight: 700; }
@media (max-width: 760px) { .benefit-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); } header { align-items: flex-start; flex-direction: column; } header > span { text-align: left; } }
@media (max-width: 480px) { .activity-list li { grid-template-columns: minmax(0,1fr) auto; } .activity-list time { grid-column: 1 / -1; } }
@media (max-width: 767px) {
  .benefits-panel { margin-top: 12px; padding: 12px; border-radius: 14px; }
  details { padding: 8px 10px; }
  summary { min-height: 28px; font-size: 12px; }
  .activity-list li { font-size: 12px; padding: 6px 8px; }
  .empty { font-size: 12px; }
  .benefit-grid small { font-size: 10px; }
}
</style>
