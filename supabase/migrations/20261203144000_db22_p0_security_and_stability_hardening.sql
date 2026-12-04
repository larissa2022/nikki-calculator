begin;

-- DB-22 P0 安全止血与底层稳定性补丁：
-- 1. 收紧 public.profiles 全站读策略，消除任意登录用户拖取他人邮箱与档案漏洞。
-- 2. 清除 public.clothes 硬编码个人邮箱与过期 role='admin' 策略；撤销核心表多余 TRUNCATE/写权限。
-- 3. 修复 DB-21 重入触发器误封正常退回轮次（DB-7 / DB-12）的问题。
-- 4. 将 4 个管理员 SECURITY DEFINER RPC 的权限校验前置，杜绝普通用户枚举内部状态。
-- 5. 消除 pg_cron 月度冻结与管理员轮换的“每月 1 日单点故障”，支持非 1 日自动幂等补跑。

-- =====================================================================
-- 1. 核心表 RLS 与最小表级权限收口
-- =====================================================================

drop policy if exists "允许已登录用户读取档案" on public.profiles;
drop policy if exists "允许超管读取档案" on public.profiles;

create policy "允许超管读取档案"
on public.profiles
for select
to authenticated
using (public.is_super_admin());

revoke all on table public.profiles from anon, authenticated;
grant select, update on table public.profiles to authenticated;

drop policy if exists "管理员权限" on public.clothes;
drop policy if exists "仅管理员可操作图鉴" on public.clothes;

revoke all on table public.clothes from anon, authenticated;
grant select on table public.clothes to anon, authenticated;

revoke all on table public.user_quotas from anon, authenticated;
grant select on table public.user_quotas to authenticated;

revoke all on table public.user_wardrobes from anon, authenticated;
grant select, insert, update on table public.user_wardrobes to authenticated;

-- =====================================================================
-- 2. 修复 DB-21 重入触发器：仅限制被永久驳回（status = 'rejected'）后的重开轮次
-- =====================================================================

create or replace function private_db2.enforce_v21_candidate_reentry_eligibility()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.submitted_by is null then
    return new;
  end if;

  if exists (
    select 1
    from public.re_review_candidates as prior
    where prior.re_review_item_id = new.re_review_item_id
      and prior.id <> new.id
      and prior.status = 'rejected'
      and (
        prior.submitted_by = new.submitted_by
        or exists (
          select 1 from public.jury_votes as vote
          where vote.candidate_id = prior.id
            and vote.user_id = new.submitted_by
        )
        or exists (
          select 1
          from public.community_admin_actions as action
          join public.community_admin_action_signatures as signature on signature.action_id = action.id
          where action.target_record_id = prior.id
            and action.action_type in ('jury_permanent_reject', 'jury_reopen')
            and signature.signer_user_id = new.submitted_by
        )
      )
  ) then
    raise exception using errcode = '42501', message = '原候选提交者、共签者或原轮次投票者不能提交纠错后的新候选';
  end if;

  return new;
end;
$$;

create or replace function private_db2.enforce_v21_jury_vote_reentry_eligibility()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item_id uuid;
begin
  select candidate.re_review_item_id into v_item_id
  from public.re_review_candidates as candidate
  where candidate.id = new.candidate_id;

  if exists (
    select 1
    from public.re_review_candidates as prior
    where prior.re_review_item_id = v_item_id
      and prior.id <> new.candidate_id
      and prior.status = 'rejected'
      and (
        prior.submitted_by = new.user_id
        or exists (
          select 1 from public.jury_votes as prior_vote
          where prior_vote.candidate_id = prior.id
            and prior_vote.user_id = new.user_id
        )
        or exists (
          select 1
          from public.community_admin_actions as action
          join public.community_admin_action_signatures as signature on signature.action_id = action.id
          where action.target_record_id = prior.id
            and action.action_type in ('jury_permanent_reject', 'jury_reopen')
            and signature.signer_user_id = new.user_id
        )
      )
  ) then
    raise exception using errcode = '42501', message = '原候选提交者、共签者或原轮次投票者不能参与纠错后的新一轮投票';
  end if;

  return new;
end;
$$;

revoke all on function private_db2.enforce_v21_candidate_reentry_eligibility()
  from public, anon, authenticated, service_role;
revoke all on function private_db2.enforce_v21_jury_vote_reentry_eligibility()
  from public, anon, authenticated, service_role;

-- =====================================================================
-- 3. 管理员 SECURITY DEFINER RPC 鉴权前置，杜绝普通用户探测内部状态
-- =====================================================================

create or replace function public.review_low_risk_clothes_candidate(
  p_representative_pending_id bigint,
  p_action text,
  p_reason text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_term public.admin_terms%rowtype;
  v_candidate record;
  v_decision_id uuid;
  v_result jsonb;
  v_updated integer;
begin
  if v_user_id is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '请先登录';
  end if;

  select * into v_term from private_db2.current_admin_term(v_user_id);
  if v_term.id is null and not public.is_super_admin() then
    raise exception using errcode = '42501', message = '当前管理员任期无效';
  end if;

  if p_action not in ('approved', 'rejected') then
    raise exception using errcode = '22023', message = '审核决定只能是通过或驳回';
  end if;
  if p_action = 'rejected' and nullif(pg_catalog.btrim(coalesce(p_reason, '')), '') is null then
    raise exception using errcode = '22023', message = '驳回必须填写原因';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('db15:low-risk-review:' || p_representative_pending_id::text, 0)
  );

  select decision.id into v_decision_id
  from public.admin_review_decisions as decision
  join public.admin_review_decision_sources as source on source.decision_id = decision.id
  where source.pending_id = p_representative_pending_id
    and decision.action = p_action
  order by decision.created_at desc
  limit 1;
  if found then
    return pg_catalog.jsonb_build_object('already_completed', true, 'decision_id', v_decision_id);
  end if;

  select * into v_candidate
  from private_db2.low_risk_clothes_candidates(v_user_id) as candidate
  where candidate.representative_pending_id = p_representative_pending_id;
  if not found then
    raise exception using errcode = '40001', message = '候选状态已变化、人数不足、存在并列、正式库已有或审核者参与过提交';
  end if;

  if p_action = 'approved' then
    if v_term.id is not null then
      insert into private_db2.admin_review_authorizations (transaction_id, user_id, term_id)
      values (pg_catalog.txid_current(), v_user_id, v_term.id)
      on conflict (transaction_id, user_id) do nothing;
    end if;

    v_result := public.approve_pending_clothes_arbitration(
      'custom_admin_' || pg_catalog.substr(v_candidate.candidate_key, 1, 20),
      v_candidate.name, v_candidate.game_id, v_candidate.category,
      v_candidate.stars, v_candidate.scores, null, null,
      v_candidate.tags, v_candidate.adopted_pending_ids, false
    );

    if v_term.id is not null then
      delete from private_db2.admin_review_authorizations
      where transaction_id = pg_catalog.txid_current() and user_id = v_user_id;
    end if;
  else
    update public.pending_clothes
    set status = 'rejected'
    where id = any(v_candidate.adopted_pending_ids) and status = 'pending';
    get diagnostics v_updated = row_count;
    if v_updated <> pg_catalog.cardinality(v_candidate.adopted_pending_ids) then
      raise exception using errcode = '40001', message = '申请状态已变化，本次驳回已整体回滚';
    end if;
    v_result := pg_catalog.jsonb_build_object('rejected_count', v_updated);
  end if;

  insert into public.admin_review_decisions (
    reviewer_user_id, admin_term_id, action, reason, candidate_key,
    adopted_payload, adopted_pending_ids, all_source_pending_ids
  ) values (
    v_user_id, v_term.id, p_action, nullif(pg_catalog.btrim(coalesce(p_reason, '')), ''),
    v_candidate.candidate_key,
    pg_catalog.jsonb_build_object(
      'name', v_candidate.name, 'category', v_candidate.category,
      'game_id', v_candidate.game_id, 'stars', v_candidate.stars,
      'scores', v_candidate.scores, 'tags', v_candidate.tags
    ),
    v_candidate.adopted_pending_ids, v_candidate.all_source_pending_ids
  ) returning id into v_decision_id;

  insert into public.admin_review_decision_sources (decision_id, pending_id, is_adopted)
  select v_decision_id, source.pending_id,
    source.pending_id = any(v_candidate.adopted_pending_ids)
  from pg_catalog.unnest(v_candidate.all_source_pending_ids) as source(pending_id);

  return coalesce(v_result, '{}'::jsonb) || pg_catalog.jsonb_build_object(
    'already_completed', false, 'decision_id', v_decision_id
  );
end;
$$;

create or replace function public.review_pending_suit(
  p_name text,
  p_decision text,
  p_reason text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_super boolean := public.is_super_admin();
  v_name text := pg_catalog.btrim(coalesce(p_name, ''));
  v_decision text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_decision, '')));
  v_action_type text;
  v_reason text;
  v_target_key text;
  v_signing jsonb;
  v_payload jsonb;
  v_pending_ids jsonb := '[]'::jsonb;
  v_suit_id uuid;
  v_pending_count bigint := 0;
  v_approved_count bigint := 0;
  v_rejected_count bigint := 0;
  v_processed_count bigint := 0;
  v_suit_existed boolean := false;
  v_result jsonb;
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true'
    or (
      not v_super
      and not private_db2.is_effective_ordinary_admin(v_actor, pg_catalog.now())
    ) then
    raise exception using errcode = '42501', message = '仅当前有效管理员可审核套装';
  end if;

  if v_name = '' then
    raise exception using errcode = '22023', message = '套装名称不能为空';
  end if;
  if v_decision not in ('approve', 'reject', 'create') then
    raise exception using errcode = '22023', message = '套装操作必须是 approve、reject 或 create';
  end if;
  if v_decision = 'create' and not v_super then
    raise exception using errcode = '42501', message = '无待审来源的极速创建仅保留给站长';
  end if;

  v_target_key := 'suit:' || v_name;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('V21:community:' || v_target_key, 0)
  );

  select
    pg_catalog.count(*) filter (where pending.status = 'pending'),
    pg_catalog.count(*) filter (where pending.status = 'approved'),
    pg_catalog.count(*) filter (where pending.status = 'rejected'),
    coalesce(
      pg_catalog.jsonb_agg(pg_catalog.to_jsonb(pending.id) order by pending.id)
        filter (where pending.status = 'pending'),
      '[]'::jsonb
    )
  into v_pending_count, v_approved_count, v_rejected_count, v_pending_ids
  from public.pending_suits as pending
  where pending.name = v_name;

  select suit.id into v_suit_id
  from public.suits as suit
  where suit.name = v_name;
  v_suit_existed := found;

  if v_decision = 'approve' and v_pending_count = 0 then
    if v_approved_count > 0 and v_suit_id is not null then
      return pg_catalog.jsonb_build_object(
        'name', v_name,
        'decision', 'approved',
        'suit_id', v_suit_id,
        'processed_count', 0,
        'idempotent', true,
        'status', 'executed'
      );
    end if;
    if v_rejected_count > 0 then
      raise exception using errcode = '40001', message = '该名称已有驳回记录，请先由用户重新提交后再审核';
    end if;
    raise exception using errcode = 'P0002', message = '没有可批准的待审核套装申请';
  end if;

  if v_decision = 'reject' and v_pending_count = 0 then
    if v_rejected_count > 0 and v_approved_count = 0 then
      return pg_catalog.jsonb_build_object(
        'name', v_name,
        'decision', 'rejected',
        'suit_id', null,
        'processed_count', 0,
        'idempotent', true,
        'status', 'executed'
      );
    end if;
    if v_approved_count > 0 then
      raise exception using errcode = '40001', message = '该套装申请已批准，不能直接改为驳回；请发起纠错';
    end if;
    raise exception using errcode = 'P0002', message = '没有可驳回的待审核套装申请';
  end if;

  if v_decision = 'create' and v_pending_count = 0
    and (v_approved_count > 0 or v_rejected_count > 0) then
    raise exception using errcode = '40001', message = '该名称已有审核历史，不能使用极速创建';
  end if;

  v_action_type := case v_decision
    when 'approve' then 'suit_approve'
    when 'reject' then 'suit_reject'
    else 'suit_create'
  end;

  v_reason := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  if v_reason is null and v_decision = 'reject' then
    select action.reason into v_reason
    from public.community_admin_actions as action
    where action.action_type = 'suit_reject'
      and action.target_key = v_target_key
      and action.status = 'proposed'
      and action.expires_at > pg_catalog.now()
    order by action.created_at, action.id
    limit 1;
  end if;
  if v_reason is null then
    v_reason := case v_decision
      when 'approve' then '确认套装申请符合正式入库条件'
      when 'create' then '站长在服装仲裁中受控创建正式套装'
      else null
    end;
  end if;
  if v_reason is null then
    raise exception using errcode = '22023', message = '驳回套装必须填写原因';
  end if;

  v_payload := pg_catalog.jsonb_build_object(
    'name', v_name,
    'decision', v_decision,
    'pending_ids', v_pending_ids
  );

  v_signing := private_db2.sign_community_admin_action(
    v_action_type,
    v_target_key,
    null::uuid,
    null::uuid,
    v_payload,
    v_reason,
    2::smallint,
    null::uuid
  );

  if coalesce((v_signing->>'already_executed')::boolean, false) then
    return coalesce(v_signing->'result', '{}'::jsonb)
      || pg_catalog.jsonb_build_object('idempotent', true);
  end if;

  if not coalesce((v_signing->>'ready')::boolean, false) then
    return pg_catalog.jsonb_build_object(
      'name', v_name,
      'decision', v_decision,
      'status', 'awaiting_cosign',
      'action_id', v_signing->>'action_id',
      'signature_count', (v_signing->>'signature_count')::integer,
      'required_signatures', (v_signing->>'required_signatures')::integer,
      'idempotent', false
    );
  end if;

  if v_decision in ('approve', 'create') then
    if v_suit_id is null then
      insert into public.suits (name)
      values (v_name)
      on conflict (name) do nothing
      returning id into v_suit_id;

      if v_suit_id is null then
        select suit.id into strict v_suit_id
        from public.suits as suit
        where suit.name = v_name;
      end if;
    end if;

    update public.pending_suits
    set status = 'approved'
    where name = v_name and status = 'pending';
    get diagnostics v_processed_count = row_count;

    v_result := pg_catalog.jsonb_build_object(
      'name', v_name,
      'decision', 'approved',
      'suit_id', v_suit_id,
      'processed_count', v_processed_count,
      'idempotent', v_suit_existed and v_processed_count = 0
    );
  else
    update public.pending_suits
    set status = 'rejected'
    where name = v_name and status = 'pending';
    get diagnostics v_processed_count = row_count;

    if v_processed_count = 0 then
      raise exception using errcode = '40001', message = '套装申请状态已变化，请刷新后重试';
    end if;

    v_result := pg_catalog.jsonb_build_object(
      'name', v_name,
      'decision', 'rejected',
      'suit_id', null,
      'processed_count', v_processed_count,
      'idempotent', false
    );
  end if;

  return private_db2.finish_community_admin_action(
    (v_signing->>'action_id')::uuid,
    v_result
  );
end;
$$;

create or replace function public.admin_reject_jury_candidate(
  p_candidate_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_super boolean := public.is_super_admin();
  v_candidate public.re_review_candidates%rowtype;
  v_item public.re_review_items%rowtype;
  v_existing_decision public.jury_admin_decisions%rowtype;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_target_key text := 'jury:' || coalesce(p_candidate_id::text, '');
  v_signing jsonb;
  v_result jsonb;
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '需要登录后才能执行管理员终审';
  end if;
  if not v_super
    and not private_db2.is_effective_ordinary_admin(v_actor, pg_catalog.now()) then
    raise exception using errcode = '42501', message = '仅当前有效管理员可执行管理员终审';
  end if;
  if v_reason is null then
    raise exception using errcode = '22023', message = '永久驳回必须填写终审理由';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('V21:community:' || v_target_key, 0)
  );

  select decision.* into v_existing_decision
  from public.jury_admin_decisions as decision
  where decision.candidate_id = p_candidate_id;

  if v_existing_decision.id is not null then
    return pg_catalog.jsonb_build_object(
      'candidate_id', v_existing_decision.candidate_id,
      're_review_item_id', v_existing_decision.re_review_item_id,
      'status', 'rejected',
      'idempotent', true,
      'action_id', v_existing_decision.community_action_id
    );
  end if;

  select candidate.* into v_candidate
  from public.re_review_candidates as candidate
  where candidate.id = p_candidate_id
  for update;

  if v_candidate.id is null or v_candidate.status not in ('voting', 'returned') then
    raise exception using errcode = '55000', message = '待审核内容不存在或当前不能永久驳回';
  end if;

  select item.* into v_item
  from public.re_review_items as item
  where item.id = v_candidate.re_review_item_id
  for update;

  if v_item.id is null or v_item.status not in ('pending', 'voting', 'failed')
    or (v_candidate.status = 'voting' and v_item.status <> 'voting')
    or (v_candidate.status = 'returned' and v_item.status not in ('pending', 'failed'))
    or exists (
      select 1
      from public.re_review_candidates as active_candidate
      where active_candidate.re_review_item_id = v_item.id
        and active_candidate.status = 'voting'
        and active_candidate.id <> v_candidate.id
    ) then
    raise exception using errcode = '55000', message = '该内容已不是当前可终审轮次';
  end if;

  if not v_super and (
    v_candidate.submitted_by is not distinct from v_actor
    or v_item.submitted_by is not distinct from v_actor
    or exists (
      select 1 from public.pending_clothes as primary_source
      where primary_source.id = v_item.source_pending_id
        and primary_source.submitted_by = v_actor
    )
    or exists (
      select 1 from public.re_review_item_sources as source
      where source.re_review_item_id = v_item.id
        and source.source_user_id = v_actor
    )
    or exists (
      select 1 from public.jury_votes as vote
      where vote.candidate_id = v_candidate.id
        and vote.user_id = v_actor
    )
  ) then
    raise exception using errcode = '42501', message = '普通管理员不能终审自己提交、参与或投票过的数据';
  end if;

  v_signing := private_db2.sign_community_admin_action(
    'jury_permanent_reject',
    v_target_key,
    null::uuid,
    v_candidate.id,
    pg_catalog.jsonb_build_object(
      'candidate_id', v_candidate.id,
      're_review_item_id', v_item.id,
      'decision', 'rejected'
    ),
    v_reason,
    2::smallint,
    null::uuid
  );

  if coalesce((v_signing->>'already_executed')::boolean, false) then
    return coalesce(v_signing->'result', '{}'::jsonb)
      || pg_catalog.jsonb_build_object('idempotent', true);
  end if;

  if not coalesce((v_signing->>'ready')::boolean, false) then
    return pg_catalog.jsonb_build_object(
      'candidate_id', v_candidate.id,
      're_review_item_id', v_item.id,
      'status', 'awaiting_cosign',
      'action_id', v_signing->>'action_id',
      'signature_count', (v_signing->>'signature_count')::integer,
      'required_signatures', (v_signing->>'required_signatures')::integer,
      'idempotent', false
    );
  end if;

  if exists (
    select 1
    from public.community_admin_action_signatures as signature
    join public.community_admin_actions as action on action.id = signature.action_id
    where action.id = (v_signing->>'action_id')::uuid
      and signature.signature_source = 'ordinary_admin'
      and (
        v_candidate.submitted_by is not distinct from signature.signer_user_id
        or v_item.submitted_by is not distinct from signature.signer_user_id
        or exists (
          select 1 from public.pending_clothes as primary_source
          where primary_source.id = v_item.source_pending_id
            and primary_source.submitted_by = signature.signer_user_id
        )
        or exists (
          select 1 from public.re_review_item_sources as source
          where source.re_review_item_id = v_item.id
            and source.source_user_id = signature.signer_user_id
        )
        or exists (
          select 1 from public.jury_votes as vote
          where vote.candidate_id = v_candidate.id
            and vote.user_id = signature.signer_user_id
        )
      )
  ) then
    raise exception using errcode = '42501', message = '共签人中存在提交者、来源参与者或原投票者，不能执行永久驳回';
  end if;

  insert into public.jury_admin_decisions (
    candidate_id,
    re_review_item_id,
    admin_user_id,
    decision,
    reason,
    community_action_id
  ) values (
    v_candidate.id,
    v_item.id,
    v_actor,
    'rejected',
    v_reason,
    (v_signing->>'action_id')::uuid
  );

  update public.re_review_candidates
  set status = 'rejected', resolved_at = pg_catalog.now()
  where id = v_candidate.id;

  update public.re_review_items
  set status = 'rejected',
      resolved_by = v_actor,
      resolved_at = pg_catalog.now(),
      updated_at = pg_catalog.now()
  where id = v_item.id;

  v_result := pg_catalog.jsonb_build_object(
    'candidate_id', v_candidate.id,
    're_review_item_id', v_item.id,
    'status', 'rejected',
    'idempotent', false
  );

  return private_db2.finish_community_admin_action(
    (v_signing->>'action_id')::uuid,
    v_result
  );
end;
$$;

create or replace function public.submit_admin_governance_action(
  p_action_type text,
  p_target_user_id uuid default null,
  p_target_record_id uuid default null,
  p_reason text default null,
  p_starts_at timestamptz default null,
  p_ends_at timestamptz default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_super boolean := public.is_super_admin();
  v_action_type text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_action_type, '')));
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_target_key text;
  v_target_user_id uuid := p_target_user_id;
  v_target_record_id uuid := p_target_record_id;
  v_payload jsonb;
  v_signing jsonb;
  v_result jsonb;
  v_now timestamptz := pg_catalog.now();
  v_term public.admin_terms%rowtype;
  v_current public.admin_terms%rowtype;
  v_exclusion public.admin_candidate_exclusions%rowtype;
  v_new_id uuid;
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '需要登录后才能参与管理员治理';
  end if;
  if not v_super
    and not private_db2.is_effective_ordinary_admin(v_actor, v_now) then
    raise exception using errcode = '42501', message = '仅当前有效管理员可参与管理员治理';
  end if;
  if v_reason is null then
    raise exception using errcode = '22023', message = '管理员治理事项必须填写原因';
  end if;
  if v_action_type not in (
    'manual_term_create',
    'term_end',
    'candidate_exclusion_create',
    'candidate_exclusion_revoke'
  ) then
    raise exception using errcode = '22023', message = '不支持的管理员治理动作';
  end if;
  if v_action_type in ('manual_term_create', 'term_end') and not v_super then
    raise exception using errcode = '42501', message = '手动任期只能由站长处理';
  end if;

  if v_action_type = 'manual_term_create' then
    if v_target_user_id is null then
      raise exception using errcode = '22023', message = '手动任期必须选择目标用户';
    end if;
    if p_ends_at is null or p_ends_at <= v_now or p_ends_at > v_now + interval '31 days' then
      raise exception using errcode = '22023', message = '手动任期结束时间必须在未来 31 天内';
    end if;
    if exists (
      select 1 from public.profiles as profile
      where profile.id = v_target_user_id
        and (profile.role_level = 2 or profile.role = 'super_admin')
    ) then
      raise exception using errcode = '22023', message = '超级管理员不需要普通管理员任期';
    end if;
    select * into v_current
    from private_db2.current_admin_term(v_target_user_id, v_now);
    if v_current.source in ('manual', 'legacy_transition') then
      raise exception using errcode = '23505', message = '该用户已有有效手动或过渡任期';
    end if;
    v_target_key := 'term-user:' || v_target_user_id::text;
    v_payload := pg_catalog.jsonb_build_object(
      'action', v_action_type,
      'target_user_id', v_target_user_id,
      'ends_at', p_ends_at
    );
  elsif v_action_type = 'term_end' then
    if v_target_record_id is null then
      raise exception using errcode = '22023', message = '提前结束任期必须选择目标任期';
    end if;
    select * into v_term
    from public.admin_terms as term
    where term.id = v_target_record_id
      and term.status = 'active'
      and term.scheduled_end_at > v_now
    for update;
    if v_term.id is null then
      raise exception using errcode = 'P0002', message = '目标任期不存在或已经结束';
    end if;
    v_target_user_id := v_term.user_id;
    v_target_key := 'term:' || v_term.id::text;
    v_payload := pg_catalog.jsonb_build_object(
      'action', v_action_type,
      'term_id', v_term.id,
      'target_user_id', v_term.user_id,
      'scheduled_end_at', v_term.scheduled_end_at
    );
  elsif v_action_type = 'candidate_exclusion_create' then
    if v_target_user_id is null or p_starts_at is null or p_ends_at is null
      or p_ends_at <= p_starts_at or p_ends_at <= v_now then
      raise exception using errcode = '22023', message = '候选排除的用户、原因和有效期必须完整，结束时间必须晚于当前时间';
    end if;
    if exists (
      select 1 from public.profiles as profile
      where profile.id = v_target_user_id
        and (profile.role_level = 2 or profile.role = 'super_admin')
    ) then
      raise exception using errcode = '42501', message = '普通管理员治理不能排除超级管理员';
    end if;
    v_target_key := 'exclusion-user:' || v_target_user_id::text;
    v_payload := pg_catalog.jsonb_build_object(
      'action', v_action_type,
      'target_user_id', v_target_user_id,
      'starts_at', p_starts_at,
      'ends_at', p_ends_at
    );
  else
    if v_target_record_id is null then
      raise exception using errcode = '22023', message = '撤销候选排除必须选择目标记录';
    end if;
    select * into v_exclusion
    from public.admin_candidate_exclusions as exclusion
    where exclusion.id = v_target_record_id
      and exclusion.revoked_at is null
      and exclusion.ends_at > v_now
    for update;
    if v_exclusion.id is null then
      raise exception using errcode = 'P0002', message = '候选排除不存在、已撤销或已过期';
    end if;
    v_target_user_id := v_exclusion.user_id;
    v_target_key := 'exclusion:' || v_exclusion.id::text;
    v_payload := pg_catalog.jsonb_build_object(
      'action', v_action_type,
      'exclusion_id', v_exclusion.id,
      'target_user_id', v_exclusion.user_id,
      'ends_at', v_exclusion.ends_at
    );
  end if;

  v_signing := private_db2.sign_community_admin_action(
    v_action_type,
    v_target_key,
    v_target_user_id,
    v_target_record_id,
    v_payload,
    v_reason,
    3::smallint,
    null::uuid
  );

  if coalesce((v_signing->>'already_executed')::boolean, false) then
    return coalesce(v_signing->'result', '{}'::jsonb)
      || pg_catalog.jsonb_build_object('idempotent', true);
  end if;

  if not coalesce((v_signing->>'ready')::boolean, false) then
    return pg_catalog.jsonb_build_object(
      'action_type', v_action_type,
      'status', 'awaiting_cosign',
      'action_id', v_signing->>'action_id',
      'signature_count', (v_signing->>'signature_count')::integer,
      'required_signatures', (v_signing->>'required_signatures')::integer,
      'idempotent', false
    );
  end if;

  if v_action_type = 'manual_term_create' then
    select * into v_current
    from private_db2.current_admin_term(v_target_user_id, v_now);
    if v_current.source in ('manual', 'legacy_transition') then
      raise exception using errcode = '23505', message = '该用户已有有效手动或过渡任期';
    end if;
    if v_current.source = 'monthly' then
      update public.admin_terms
      set status = 'revoked',
          ended_at = v_now,
          ended_by = v_actor,
          end_reason = '社区共签转为独立手动任期：' || v_reason
      where id = v_current.id;
    end if;

    insert into public.admin_terms (
      user_id,
      source,
      reason,
      starts_at,
      scheduled_end_at,
      granted_by
    ) values (
      v_target_user_id,
      'manual',
      v_reason,
      v_now,
      p_ends_at,
      v_actor
    ) returning id into v_new_id;

    if v_current.source = 'monthly' then
      perform private_db2.fill_monthly_admin_vacancies(v_current.service_month);
    end if;
    v_result := pg_catalog.jsonb_build_object(
      'action_type', v_action_type,
      'term_id', v_new_id,
      'target_user_id', v_target_user_id,
      'status', 'executed',
      'idempotent', false
    );
  elsif v_action_type = 'term_end' then
    update public.admin_terms
    set status = 'revoked',
        ended_at = v_now,
        ended_by = v_actor,
        end_reason = v_reason
    where id = v_term.id
      and status = 'active'
      and scheduled_end_at > v_now;
    if not found then
      raise exception using errcode = '40001', message = '目标任期状态已变化，请刷新后重试';
    end if;
    if v_term.source = 'monthly' then
      perform private_db2.fill_monthly_admin_vacancies(v_term.service_month);
    end if;
    v_result := pg_catalog.jsonb_build_object(
      'action_type', v_action_type,
      'term_id', v_term.id,
      'target_user_id', v_term.user_id,
      'status', 'executed',
      'idempotent', false
    );
  elsif v_action_type = 'candidate_exclusion_create' then
    insert into public.admin_candidate_exclusions (
      user_id,
      reason,
      starts_at,
      ends_at,
      created_by
    ) values (
      v_target_user_id,
      v_reason,
      p_starts_at,
      p_ends_at,
      v_actor
    ) returning id into v_new_id;

    select * into v_current
    from private_db2.current_admin_term(v_target_user_id, v_now);
    if v_current.source = 'monthly' then
      update public.admin_terms
      set status = 'revoked',
          ended_at = v_now,
          ended_by = v_actor,
          end_reason = '社区共签新增候选排除：' || v_reason
      where id = v_current.id;
      perform private_db2.fill_monthly_admin_vacancies(v_current.service_month);
    end if;
    v_result := pg_catalog.jsonb_build_object(
      'action_type', v_action_type,
      'exclusion_id', v_new_id,
      'target_user_id', v_target_user_id,
      'status', 'executed',
      'idempotent', false
    );
  else
    update public.admin_candidate_exclusions
    set revoked_at = v_now,
        revoked_by = v_actor
    where id = v_exclusion.id
      and revoked_at is null
      and ends_at > v_now;
    if not found then
      raise exception using errcode = '40001', message = '候选排除状态已变化，请刷新后重试';
    end if;
    v_result := pg_catalog.jsonb_build_object(
      'action_type', v_action_type,
      'exclusion_id', v_exclusion.id,
      'target_user_id', v_exclusion.user_id,
      'status', 'executed',
      'idempotent', false
    );
  end if;

  return private_db2.finish_community_admin_action(
    (v_signing->>'action_id')::uuid,
    v_result
  );
end;
$$;

revoke all on function public.review_low_risk_clothes_candidate(bigint, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.review_low_risk_clothes_candidate(bigint, text, text)
  to authenticated, service_role;

revoke all on function public.review_pending_suit(text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.review_pending_suit(text, text, text)
  to authenticated, service_role;

revoke all on function public.admin_reject_jury_candidate(uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.admin_reject_jury_candidate(uuid, text)
  to authenticated, service_role;

revoke all on function public.submit_admin_governance_action(text, uuid, uuid, text, timestamptz, timestamptz)
  from public, anon, authenticated, service_role;
grant execute on function public.submit_admin_governance_action(text, uuid, uuid, text, timestamptz, timestamptz)
  to authenticated, service_role;

-- =====================================================================
-- 4. 消除 pg_cron 月度冻结与管理员轮换的“每月 1 日单点故障”
-- =====================================================================

create or replace function private_db2.freeze_previous_month_if_due(
  p_run_at timestamptz default pg_catalog.now()
)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_local_date date := pg_catalog.timezone('Asia/Shanghai', p_run_at)::date;
  v_target_month date := (
    pg_catalog.date_trunc('month', v_local_date::timestamp) - interval '1 month'
  )::date;
  v_already_frozen boolean;
  v_frozen_count bigint;
begin
  select exists (
    select 1
    from private_db2.points_leaderboard_months as month
    where month.month_start = v_target_month
  ) into v_already_frozen;

  -- 非每月 1 日且上月已冻结时保持静默 no-op；若 1 日因故障漏冻结，后续日期自动补执行。
  if extract(day from v_local_date) <> 1 and v_already_frozen then
    return 0;
  end if;

  v_frozen_count := private_db2.freeze_points_leaderboard_month(v_target_month);
  perform private_db2.refresh_monthly_lv4_experiences(p_run_at);
  return v_frozen_count;
end;
$$;

create or replace function private_db2.rotate_monthly_admins_if_due(
  p_run_at timestamptz default pg_catalog.now()
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_local_date date := pg_catalog.timezone('Asia/Shanghai', p_run_at)::date;
  v_service_month date := pg_catalog.date_trunc('month', v_local_date::timestamp)::date;
  v_source_month date := (v_service_month - interval '1 month')::date;
  v_already_captured boolean;
  v_captured integer := 0;
  v_granted integer := 0;
begin
  select exists (
    select 1
    from private_db2.admin_rotation_candidates as candidate
    where candidate.service_month = v_service_month
  ) into v_already_captured;

  -- 非每月 1 日且本月已完成轮换快照时保持 not_due；若 1 日因延迟或故障未完成，后续日期自动自愈补齐。
  if extract(day from v_local_date) <> 1 and v_already_captured then
    return pg_catalog.jsonb_build_object('status', 'not_due', 'granted', 0);
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('db15:monthly-admins:' || v_service_month::text, 0)
  );

  if not exists (
    select 1 from private_db2.points_leaderboard_months as month
    where month.month_start = v_source_month
  ) then
    return pg_catalog.jsonb_build_object(
      'status', 'leaderboard_not_frozen', 'service_month', v_service_month, 'granted', 0
    );
  end if;

  if not exists (
    select 1 from private_db2.admin_rotation_candidates as candidate
    where candidate.service_month = v_service_month
  ) then
    with boundary as (
      select v_source_month::timestamp at time zone 'Asia/Shanghai' as starts_at,
        v_service_month::timestamp at time zone 'Asia/Shanghai' as ends_at
    ), actions as (
      select ledger.user_id, pg_catalog.count(*)::integer as action_count,
        pg_catalog.max(ledger.occurred_at) as last_action_at
      from public.points_ledger as ledger cross join boundary
      where ledger.status = 'awarded' and ledger.delta > 0
        and ledger.source_type <> 'level_bonus'
        and ledger.user_id is not null
        and ledger.occurred_at >= boundary.starts_at
        and ledger.occurred_at < boundary.ends_at
      group by ledger.user_id
    ), cumulative as (
      select ledger.user_id, coalesce(pg_catalog.sum(ledger.delta), 0)::bigint as total_points
      from public.points_ledger as ledger cross join boundary
      where ledger.status = 'awarded' and ledger.user_id is not null
        and ledger.occurred_at < boundary.ends_at
      group by ledger.user_id
    ), source as (
      select snapshot.user_id, snapshot.points,
        coalesce(actions.action_count, 0) as action_count,
        coalesce(actions.last_action_at, snapshot.frozen_at) as last_action_at,
        private_db2.level_for_points(coalesce(cumulative.total_points, 0)) as level_at_snapshot,
        profile.role, profile.role_level, account.id is not null as account_exists,
        exists (
          select 1 from public.admin_terms as term
          where term.user_id = snapshot.user_id and term.status = 'active'
            and term.starts_at < (v_service_month + interval '1 month')::timestamp at time zone 'Asia/Shanghai'
            and term.scheduled_end_at > v_service_month::timestamp at time zone 'Asia/Shanghai'
        ) as has_term,
        exists (
          select 1 from public.admin_candidate_exclusions as exclusion
          where exclusion.user_id = snapshot.user_id and exclusion.revoked_at is null
            and exclusion.starts_at < (v_service_month + interval '1 month')::timestamp at time zone 'Asia/Shanghai'
            and exclusion.ends_at > v_service_month::timestamp at time zone 'Asia/Shanghai'
        ) as excluded
      from private_db2.points_leaderboard_monthly_snapshots as snapshot
      left join actions on actions.user_id = snapshot.user_id
      left join cumulative on cumulative.user_id = snapshot.user_id
      left join auth.users as account on account.id = snapshot.user_id
      left join public.profiles as profile on profile.id = snapshot.user_id
      where snapshot.month_start = v_source_month and snapshot.user_id is not null
    ), ranked as (
      select source.*, pg_catalog.row_number() over (
        order by source.points desc, source.action_count desc,
          source.last_action_at asc, source.user_id asc
      )::integer as candidate_order
      from source
    )
    insert into private_db2.admin_rotation_candidates (
      service_month, source_month, user_id, frozen_points,
      qualifying_action_count, tie_break_at, candidate_order,
      eligibility_status, skip_reason, level_at_snapshot
    )
    select v_service_month, v_source_month, ranked.user_id, ranked.points,
      ranked.action_count, ranked.last_action_at, ranked.candidate_order,
      case when ranked.account_exists and ranked.level_at_snapshot >= 2
        and ranked.action_count >= 5
        and not (coalesce(ranked.role_level, 0) = 2 or ranked.role = 'super_admin')
        and not ranked.has_term and not ranked.excluded
        then 'eligible' else 'skipped' end,
      case
        when not ranked.account_exists then '账号已注销'
        when ranked.level_at_snapshot < 2 then '冻结时等级低于 Lv2'
        when ranked.action_count < 5 then '上月有效行为不足 5 次'
        when coalesce(ranked.role_level, 0) = 2 or ranked.role = 'super_admin' then '超级管理员不参与轮换'
        when ranked.has_term then '已有有效管理员任期'
        when ranked.excluded then '命中有效候选排除'
        else null
      end,
      ranked.level_at_snapshot
    from ranked;
    get diagnostics v_captured = row_count;
  end if;

  v_granted := private_db2.fill_monthly_admin_vacancies(v_service_month);
  return pg_catalog.jsonb_build_object(
    'status', 'completed', 'service_month', v_service_month,
    'captured', v_captured, 'granted', v_granted
  );
end;
$$;

revoke all on function private_db2.freeze_previous_month_if_due(timestamptz)
  from public, anon, authenticated, service_role;
revoke all on function private_db2.rotate_monthly_admins_if_due(timestamptz)
  from public, anon, authenticated, service_role;

comment on policy "允许超管读取档案" on public.profiles is
  'DB-22 P0 安全加固：仅本人或超级管理员可读取 profiles，禁止普通用户全表枚举他人邮箱与档案。';

commit;
