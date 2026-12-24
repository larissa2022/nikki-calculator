begin;

-- =====================================================================
-- DB-24: 修复统一审核队列 RPC (list_unified_review_queue) 查询超时
-- 根因：clothes_typed 中对 public.clothes 的 LATERAL 子查询使用
--       IS NOT DISTINCT FROM + OR + 无索引 btrim(coalesce(game_id, ''))，
--       导致每组待审服装都触发一次 public.clothes 全表扫描（N x M）。
-- 原则：纯前向性能补丁，不修改任何业务数据、表结构或权限边界。
-- =====================================================================

-- 1. 为正式图鉴表补齐 (category, btrim(coalesce(game_id, ''))) 活跃部分索引
create index if not exists clothes_active_category_game_id_idx
  on public.clothes (category, pg_catalog.btrim(coalesce(game_id, '')))
  where reverted_at is null;

-- 2. 优化 public.list_unified_review_queue：
--    - clothes_groups 分组阶段直接过滤本人提交项
--    - clothes_typed 拆分为两条可命中 B-Tree 部分索引的等值分支（并避免空 game_id 误匹配）
--    - enriched 将 unified_review_checks 的 3 次相关子查询合并为 1 次条件聚合
create or replace function public.list_unified_review_queue(
  p_filter text default 'all'
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_filter text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_filter, 'all')));
  v_is_admin boolean;
  v_items jsonb := '[]'::jsonb;
begin
  if v_user_id is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '请先登录后查看待核对大厅';
  end if;

  if v_filter not in ('all', 'new', 'fix') then
    v_filter := 'all';
  end if;

  v_is_admin := public.is_super_admin()
    or private_db2.is_effective_ordinary_admin(v_user_id, pg_catalog.now());

  with clothes_groups as (
    select
      pg_catalog.min(p.id) as rep_id,
      p.name,
      p.category,
      pg_catalog.btrim(coalesce(p.game_id, '')) as game_id,
      p.stars,
      p.scores,
      p.suit_id,
      nullif(pg_catalog.btrim(coalesce(p.temp_suit_name, '')), '') as temp_suit_name,
      nullif(pg_catalog.btrim(coalesce(p.tags, '')), '') as tags,
      p.needs_suit_review,
      pg_catalog.count(distinct p.submitted_by)::integer as submitter_count,
      pg_catalog.min(p.created_at) as created_at
    from public.pending_clothes as p
    where p.status = 'pending'
    group by
      p.name, p.category, pg_catalog.btrim(coalesce(p.game_id, '')),
      p.stars, p.scores, p.suit_id,
      nullif(pg_catalog.btrim(coalesce(p.temp_suit_name, '')), ''),
      nullif(pg_catalog.btrim(coalesce(p.tags, '')), ''),
      p.needs_suit_review
    having not coalesce(pg_catalog.bool_or(p.submitted_by = v_user_id), false)
  ),
  clothes_typed as (
    select
      case when existing.id is null then 'clothes_new' else 'clothes_complete' end as target_type,
      'clothes_pending:' || g.rep_id::text as target_key,
      coalesce(g.name, '未命名服装') as title,
      coalesce(g.category, '') || ' · 编号 ' || coalesce(g.game_id, '-') || ' · ' || coalesce(g.stars::text, '-') || '星' as subtitle,
      pg_catalog.jsonb_build_object(
        'name', g.name,
        'category', g.category,
        'game_id', g.game_id,
        'stars', g.stars,
        'scores', g.scores,
        'suit_id', g.suit_id,
        'suit_name', suit.name,
        'temp_suit_name', g.temp_suit_name,
        'tags', g.tags,
        'needs_suit_review', g.needs_suit_review
      ) as payload,
      case when existing.id is null then null::jsonb else pg_catalog.jsonb_build_object(
        'existing_id', existing.id,
        'existing_stars', existing.stars,
        'existing_suit_id', existing.suit_id,
        'existing_tags', existing.tags
      ) end as diff,
      null::text as evidence_image_path,
      g.submitter_count,
      g.created_at
    from clothes_groups as g
    left join public.suits as suit on suit.id = g.suit_id and suit.reverted_at is null
    left join lateral (
      select m.id, m.stars, m.suit_id, m.tags
      from (
        (
          select c.id, c.stars, c.suit_id, c.tags
          from public.clothes as c
          where c.reverted_at is null
            and g.category is not null
            and g.game_id <> ''
            and c.category = g.category
            and pg_catalog.btrim(coalesce(c.game_id, '')) = g.game_id
          order by c.id
          limit 1
        )
        union all
        (
          select c.id, c.stars, c.suit_id, c.tags
          from public.clothes as c
          where c.reverted_at is null
            and g.name is not null
            and g.category is not null
            and c.name = g.name
            and c.category = g.category
          order by c.id
          limit 1
        )
      ) as m
      order by m.id
      limit 1
    ) as existing on true
  ),
  suit_groups as (
    select
      'suit_new'::text as target_type,
      'suit:' || ps.name as target_key,
      ps.name as title,
      '新套装申请'::text as subtitle,
      pg_catalog.jsonb_build_object('name', ps.name) as payload,
      null::jsonb as diff,
      null::text as evidence_image_path,
      pg_catalog.count(distinct ps.submitted_by)::integer as submitter_count,
      pg_catalog.min(ps.created_at) as created_at
    from public.pending_suits as ps
    where ps.status = 'pending'
      and not exists (
        select 1 from public.suits as s where s.name = ps.name and s.reverted_at is null
      )
    group by ps.name
    having not coalesce(pg_catalog.bool_or(ps.submitted_by = v_user_id), false)
  ),
  correction_items as (
    select
      'correction'::text as target_type,
      'correction:' || r.id::text as target_key,
      coalesce(c.name, r.clothes_snapshot->>'name', '服装') as title,
      '纠错 · ' || r.field_key || ' · ' || coalesce(c.category, r.clothes_snapshot->>'category', '') as subtitle,
      pg_catalog.jsonb_build_object(
        'clothes_id', r.clothes_id,
        'field_key', r.field_key,
        'reason', r.reason,
        'proposed_patch', r.proposed_patch
      ) as payload,
      pg_catalog.jsonb_build_object(
        'field_key', r.field_key,
        'old_value', public.correction_field_value(pg_catalog.to_jsonb(c), r.field_key),
        'new_value', r.proposed_patch->r.field_key
      ) as diff,
      r.evidence_image_path,
      1::integer as submitter_count,
      r.created_at
    from public.correction_requests as r
    join public.clothes as c on c.id = r.clothes_id and c.reverted_at is null
    where r.status = 'pending'
      and r.reported_by is distinct from v_user_id
  ),
  combined as (
    select * from clothes_typed
    union all
    select * from suit_groups
    union all
    select * from correction_items
  ),
  filtered as (
    select * from combined
    where v_filter = 'all'
      or (v_filter = 'new' and target_type in ('clothes_new', 'suit_new'))
      or (v_filter = 'fix' and target_type in ('clothes_complete', 'correction'))
  ),
  enriched as (
    select
      f.*,
      coalesce(chk_stats.check_confirm_count, 0) as check_confirm_count,
      coalesce(chk_stats.flag_count, 0) as flag_count,
      chk_stats.my_verdict,
      (
        select pg_catalog.jsonb_build_object(
          'block_id', blk.id,
          'reason', blk.reason,
          'signature_count', (
            select pg_catalog.count(*)::integer
            from public.unified_permanent_block_signatures as sig
            where sig.block_id = blk.id
          ),
          'i_signed', exists (
            select 1 from public.unified_permanent_block_signatures as sig
            where sig.block_id = blk.id and sig.signer_user_id = v_user_id
          )
        )
        from public.unified_permanent_blocks as blk
        where v_is_admin
          and blk.target_type = f.target_type
          and blk.target_key = f.target_key
          and blk.status = 'pending_cosign'
        limit 1
      ) as pending_block
    from filtered as f
    left join lateral (
      select
        pg_catalog.count(*) filter (where chk.verdict = 'confirm')::integer as check_confirm_count,
        pg_catalog.count(*) filter (where chk.verdict = 'flag')::integer as flag_count,
        pg_catalog.max(chk.verdict) filter (where chk.user_id = v_user_id) as my_verdict
      from public.unified_review_checks as chk
      where chk.target_type = f.target_type
        and chk.target_key = f.target_key
    ) as chk_stats on true
  )
  select coalesce(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'target_type', e.target_type,
        'target_key', e.target_key,
        'title', e.title,
        'subtitle', e.subtitle,
        'payload', e.payload,
        'diff', e.diff,
        'evidence_image_path', e.evidence_image_path,
        'submitter_count', e.submitter_count,
        'confirm_count', e.submitter_count + e.check_confirm_count,
        'required_confirm_count', 3,
        'flag_count', e.flag_count,
        'required_flag_count', 3,
        'my_verdict', e.my_verdict,
        'pending_block', e.pending_block,
        'created_at', e.created_at
      )
      order by e.created_at asc, e.target_key asc
    ),
    '[]'::jsonb
  ) into v_items
  from enriched as e;

  return pg_catalog.jsonb_build_object(
    'is_admin', v_is_admin,
    'is_super_admin', public.is_super_admin(),
    'items', v_items
  );
end;
$$;

revoke all on function public.list_unified_review_queue(text) from public, anon, authenticated, service_role;
grant execute on function public.list_unified_review_queue(text) to authenticated, service_role;

commit;
