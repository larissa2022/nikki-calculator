// src/api/suitService.js
import { supabase } from './supabase'

const SUIT_PAGE_SIZE = 1000

export const suitService = {
  // 1. 获取所有套装列表（循环分页，避免 PostgREST 默认 1000 行上限静默截断）
  async getAllSuits({ signal } = {}) {
    try {
      const rows = []
      let from = 0

      while (true) {
        let request = supabase
          .from('suits')
          .select('id, name')
          // 按创建时间倒序，追加 id 稳定排序避免翻页漂移
          .order('created_at', { ascending: false })
          .order('id', { ascending: false })
          .range(from, from + SUIT_PAGE_SIZE - 1)

        if (signal && typeof request.abortSignal === 'function') {
          request = request.abortSignal(signal)
        }

        const { data, error } = await request
        if (error) throw error

        const page = data || []
        rows.push(...page)
        if (page.length < SUIT_PAGE_SIZE) break
        from += SUIT_PAGE_SIZE
      }

      return rows
    } catch (error) {
      console.error("❌ 数据库读取 [suits] 表失败：", error);
      throw error;
    }
  },
  // 2. 申请新建一个套装
  async applyNewSuit(name, userId) {
    const { error } = await supabase.from('pending_suits').insert([{
      name: name.trim(),
      submitted_by: userId
    }]);
    
    if (error) throw error;
    return true;
  }
}
