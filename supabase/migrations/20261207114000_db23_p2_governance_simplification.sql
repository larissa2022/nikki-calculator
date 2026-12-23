begin;

-- =====================================================================
-- DB-23 (P2-A): 社区自治与图鉴审核极简规则前向补丁
-- 依据：docs/ai/DECISIONS.md（2026-12-07 冻结的 P2 正式口径）
-- 原则：不删除、不改写、不回溯重算任何历史积分流水、审核记录或正式图鉴事实。
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. 正式图鉴与套装软撤销支持（服务管理员“管事：事后一键撤销/还原”）
-- ---------------------------------------------------------------------

alter table public.clothes
  add column if not exists reverted_at timestamptz;

alter table public.suits
  add column if not exists reverted_at timestamptz;

alter table public.clothes
  drop constraint if exists clothes_name_category_unique;

create unique index if not exists clothes_active_name_category_unique
  on public.clothes (name, category)
  where reverted_at is null;

alter table public.suits
  drop constraint if exists suits_name_key;

create unique index if not exists suits_active_name_unique
  on public.suits (name)
  where reverted_at is null;

drop policy if exists "Enable read access for all users" on public.clothes;
create policy "Enable read access for all users"
on public.clothes
for select
to anon, authenticated
using (reverted_at is null);

drop policy if exists "DB21 public suits read" on public.suits;
create policy "DB21 public suits read"
on public.suits
for select
to anon, authenticated
using (reverted_at is null);

comment on column public.clothes.reverted_at is
  'DB-23：非空表示该新建图鉴已被管理员撤销还原；公开查询自动隐藏，历史贡献与积分外键完整保留。';
comment on column public.suits.reverted_at is
  'DB-23：非空表示该新建套装已被管理员撤销还原；公开查询自动隐藏，历史外键完整保留。';

-- ---------------------------------------------------------------------
-- 2. 新建 P2 统一核对、透明审核留痕、永久拉黑双签与管理员联名罢免表
-- ---------------------------------------------------------------------

create table public.unified_review_checks (
  id uuid primary key default extensions.gen_random_uuid(),
  target_type text not null check (
    target_type in ('clothes_new', 'clothes_complete', 'suit_new', 'correction')
  ),
  target_key text not null check (nullif(pg_catalog.btrim(target_key), '') is not null),
  user_id uuid not null references auth.users (id) on delete cascade,
  verdict text not null check (verdict in ('confirm', 'flag')),
  reason text check (
    reason is null
    or (
      nullif(pg_catalog.btrim(reason), '') is not null
      and pg_catalog.char_length(pg_catalog.btrim(reason)) <= 200
    )
  ),
  created_at timestamptz not null default pg_catalog.now(),
  constraint unified_review_checks_target_user_key unique (target_type, target_key, user_id)
);

create index unified_review_checks_target_verdict_idx
  on public.unified_review_checks (target_type, target_key, verdict, created_at);

create index unified_review_checks_user_idx
  on public.unified_review_checks (user_id, created_at desc);

create table public.unified_review_actions (
  id uuid primary key default extensions.gen_random_uuid(),
  target_type text not null check (
    target_type in ('clothes_new', 'clothes_complete', 'suit_new', 'correction')
  ),
  target_key text not null check (nullif(pg_catalog.btrim(target_key), '') is not null),
  target_title text not null check (nullif(pg_catalog.btrim(target_title), '') is not null),
  action text not null check (
    action in ('approve', 'reject', 'permanent_block', 'revert')
  ),
  actor_user_id uuid references auth.users (id) on delete set null,
  actor_role text not null check (actor_role in ('auto', 'admin', 'super_admin')),
  admin_term_id uuid references public.admin_terms (id) on delete set null,
  reason text,
  before_snapshot jsonb not null default '{}'::jsonb,
  after_snapshot jsonb not null default '{}'::jsonb,
  reverted_by_action_id uuid references public.unified_review_actions (id) on delete restrict,
  reverts_action_id uuid references public.unified_review_actions (id) on delete restrict,
  created_at timestamptz not null default pg_catalog.now(),
  constraint unified_review_actions_reason_check check (
    action not in ('reject', 'permanent_block', 'revert')
    or nullif(pg_catalog.btrim(coalesce(reason, '')), '') is not null
  )
);

create index unified_review_actions_created_at_idx
  on public.unified_review_actions (created_at desc, id desc);

create index unified_review_actions_target_idx
  on public.unified_review_actions (target_type, target_key, created_at desc);

create index unified_review_actions_actor_idx
  on public.unified_review_actions (actor_user_id)
  where actor_user_id is not null;

create index unified_review_actions_admin_term_idx
  on public.unified_review_actions (admin_term_id)
  where admin_term_id is not null;

create index unified_review_actions_reverted_by_idx
  on public.unified_review_actions (reverted_by_action_id)
  where reverted_by_action_id is not null;

create index unified_review_actions_reverts_idx
  on public.unified_review_actions (reverts_action_id)
  where reverts_action_id is not null;

create table public.unified_permanent_blocks (
  id uuid primary key default extensions.gen_random_uuid(),
  target_type text not null check (
    target_type in ('clothes_new', 'clothes_complete', 'suit_new', 'correction')
  ),
  target_key text not null check (nullif(pg_catalog.btrim(target_key), '') is not null),
  target_title text not null check (nullif(pg_catalog.btrim(target_title), '') is not null),
  reason text not null check (nullif(pg_catalog.btrim(reason), '') is not null),
  status text not null default 'pending_cosign' check (
    status in ('pending_cosign', 'executed', 'cancelled')
  ),
  proposed_by uuid references auth.users (id) on delete set null,
  executed_by uuid references auth.users (id) on delete set null,
  executed_at timestamptz,
  created_at timestamptz not null default pg_catalog.now()
);

create unique index unified_permanent_blocks_active_key
  on public.unified_permanent_blocks (target_type, target_key)
  where status in ('pending_cosign', 'executed');

create index unified_permanent_blocks_proposed_by_idx
  on public.unified_permanent_blocks (proposed_by)
  where proposed_by is not null;

create index unified_permanent_blocks_executed_by_idx
  on public.unified_permanent_blocks (executed_by)
  where executed_by is not null;

create table public.unified_permanent_block_signatures (
  block_id uuid not null references public.unified_permanent_blocks (id) on delete restrict,
  signer_user_id uuid not null references auth.users (id) on delete cascade,
  admin_term_id uuid references public.admin_terms (id) on delete set null,
  signature_source text not null check (signature_source in ('admin', 'super_admin')),
  signed_at timestamptz not null default pg_catalog.now(),
  primary key (block_id, signer_user_id)
);

create index unified_permanent_block_signatures_signer_idx
  on public.unified_permanent_block_signatures (signer_user_id, signed_at desc);

create index unified_permanent_block_signatures_term_idx
  on public.unified_permanent_block_signatures (admin_term_id)
  where admin_term_id is not null;

create table public.admin_removal_votes (
  id uuid primary key default extensions.gen_random_uuid(),
  term_id uuid not null references public.admin_terms (id) on delete restrict,
  target_user_id uuid not null references auth.users (id) on delete cascade,
  voter_user_id uuid not null references auth.users (id) on delete cascade,
  voter_term_id uuid references public.admin_terms (id) on delete set null,
  reason text not null check (nullif(pg_catalog.btrim(reason), '') is not null),
  created_at timestamptz not null default pg_catalog.now(),
  constraint admin_removal_votes_term_voter_key unique (term_id, voter_user_id),
  constraint admin_removal_votes_no_self_check check (target_user_id <> voter_user_id)
);

create index admin_removal_votes_target_user_idx
  on public.admin_removal_votes (target_user_id);

create index admin_removal_votes_voter_user_idx
  on public.admin_removal_votes (voter_user_id);

create index admin_removal_votes_voter_term_idx
  on public.admin_removal_votes (voter_term_id)
  where voter_term_id is not null;

alter table public.unified_review_checks enable row level security;
alter table public.unified_review_checks force row level security;
alter table public.unified_review_actions enable row level security;
alter table public.unified_review_actions force row level security;
alter table public.unified_permanent_blocks enable row level security;
alter table public.unified_permanent_blocks force row level security;
alter table public.unified_permanent_block_signatures enable row level security;
alter table public.unified_permanent_block_signatures force row level security;
alter table public.admin_removal_votes enable row level security;
alter table public.admin_removal_votes force row level security;

revoke all on table public.unified_review_checks from public, anon, authenticated, service_role;
revoke all on table public.unified_review_actions from public, anon, authenticated, service_role;
revoke all on table public.unified_permanent_blocks from public, anon, authenticated, service_role;
revoke all on table public.unified_permanent_block_signatures from public, anon, authenticated, service_role;
revoke all on table public.admin_removal_votes from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- 3. 扩展 points_ledger 支持 P2 极简 3 档分并停用旧加分/自动倒扣/月榜体验
-- ---------------------------------------------------------------------

alter table public.points_ledger
  add column if not exists review_check_id uuid references public.unified_review_checks (id) on delete restrict,
  add column if not exists review_action_id uuid references public.unified_review_actions (id) on delete restrict,
  add column if not exists pending_suit_id uuid references public.pending_suits (id) on delete restrict;

create unique index if not exists points_ledger_review_check_id_key
  on public.points_ledger (review_check_id)
  where review_check_id is not null;

create unique index if not exists points_ledger_review_action_id_key
  on public.points_ledger (review_action_id)
  where review_action_id is not null;

create unique index if not exists points_ledger_pending_suit_id_key
  on public.points_ledger (pending_suit_id)
  where pending_suit_id is not null;

alter table public.points_ledger
  drop constraint if exists points_ledger_source_type_check,
  drop constraint if exists points_ledger_entry_shape_check;

alter table public.points_ledger
  add constraint points_ledger_source_type_check
    check (source_type in (
      'clothing_contribution',
      'suit_contribution',
      're_review_candidate',
      'jury_vote',
      'review_check',
      'admin_review',
      'correction_request',
      'level_bonus',
      'reversal'
    )),
  add constraint points_ledger_entry_shape_check
    check (
      (
        source_type = 'clothing_contribution'
        and source_id is not null
        and re_review_candidate_id is null
        and jury_vote_id is null
        and correction_request_id is null
        and review_check_id is null
        and review_action_id is null
        and pending_suit_id is null
        and bonus_of is null
        and reversal_of is null
        and delta > 0
      )
      or (
        source_type = 'suit_contribution'
        and source_id is null
        and re_review_candidate_id is null
        and jury_vote_id is null
        and correction_request_id is null
        and review_check_id is null
        and review_action_id is null
        and pending_suit_id is not null
        and bonus_of is null
        and reversal_of is null
        and delta = 10
      )
      or (
        source_type = 're_review_candidate'
        and source_id is null
        and re_review_candidate_id is not null
        and jury_vote_id is null
        and correction_request_id is null
        and review_check_id is null
        and review_action_id is null
        and pending_suit_id is null
        and bonus_of is null
        and reversal_of is null
        and delta > 0
      )
      or (
        source_type = 'jury_vote'
        and source_id is null
        and re_review_candidate_id is null
        and jury_vote_id is not null
        and correction_request_id is null
        and review_check_id is null
        and review_action_id is null
        and pending_suit_id is null
        and bonus_of is null
        and reversal_of is null
        and delta = 1
      )
      or (
        source_type = 'review_check'
        and source_id is null
        and re_review_candidate_id is null
        and jury_vote_id is null
        and correction_request_id is null
        and review_check_id is not null
        and review_action_id is null
        and pending_suit_id is null
        and bonus_of is null
        and reversal_of is null
        and delta = 2
      )
      or (
        source_type = 'admin_review'
        and source_id is null
        and re_review_candidate_id is null
        and jury_vote_id is null
        and correction_request_id is null
        and review_check_id is null
        and review_action_id is not null
        and pending_suit_id is null
        and bonus_of is null
        and reversal_of is null
        and delta = 2
      )
      or (
        source_type = 'correction_request'
        and source_id is null
        and re_review_candidate_id is null
        and jury_vote_id is null
        and correction_request_id is not null
        and review_check_id is null
        and review_action_id is null
        and pending_suit_id is null
        and bonus_of is null
        and reversal_of is null
        and delta = 5
      )
      or (
        source_type = 'level_bonus'
        and source_id is null
        and re_review_candidate_id is null
        and jury_vote_id is null
        and correction_request_id is null
        and review_check_id is null
        and review_action_id is null
        and pending_suit_id is null
        and bonus_of is not null
        and reversal_of is null
        and level_snapshot between 1 and 4
        and delta = private_db2.level_bonus_for_level(level_snapshot)
      )
      or (
        source_type = 'reversal'
        and source_id is null
        and re_review_candidate_id is null
        and jury_vote_id is null
        and correction_request_id is null
        and review_check_id is null
        and review_action_id is null
        and pending_suit_id is null
        and bonus_of is null
        and reversal_of is not null
        and delta < 0
      )
    );

-- P2：维护 user_points_state 并保持幂等，但不再叠加月榜首 Lv4 体验，也不再自动产生新等级加分流水。
create or replace function private_db2.prepare_points_ledger_entry()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_total_before bigint;
begin
  if new.user_id is null then
    new.level_snapshot := null;
    return new;
  end if;

  insert into private_db2.user_points_state (user_id, total_points, updated_at)
  values (new.user_id, 0, pg_catalog.now())
  on conflict (user_id) do nothing;

  select state.total_points into v_total_before
  from private_db2.user_points_state as state
  where state.user_id = new.user_id
  for update;

  if exists (
    select 1
    from public.points_ledger as existing
    where existing.id = new.id
      or (new.source_id is not null and existing.source_id = new.source_id)
      or (new.re_review_candidate_id is not null and existing.re_review_candidate_id = new.re_review_candidate_id)
      or (new.jury_vote_id is not null and existing.jury_vote_id = new.jury_vote_id)
      or (new.correction_request_id is not null and existing.correction_request_id = new.correction_request_id)
      or (new.review_check_id is not null and existing.review_check_id = new.review_check_id)
      or (new.review_action_id is not null and existing.review_action_id = new.review_action_id)
      or (new.pending_suit_id is not null and existing.pending_suit_id = new.pending_suit_id)
      or (new.bonus_of is not null and existing.bonus_of = new.bonus_of)
      or (new.reversal_of is not null and existing.reversal_of = new.reversal_of)
  ) then
    return null;
  end if;

  update private_db2.user_points_state as state
  set total_points = state.total_points + new.delta,
      updated_at = pg_catalog.now()
  where state.user_id = new.user_id;

  if new.source_type <> 'level_bonus' then
    new.level_snapshot := null;
  end if;

  return new;
end;
$$;

-- P2：取消新等级额外加分流水；历史 level_bonus 流水保留，仅在显式人工 reversal 时同步冲回历史关联 bonus。
create or replace function private_db2.append_level_bonus_or_reversal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bonus public.points_ledger%rowtype;
begin
  if new.source_type = 'reversal' then
    select bonus.* into v_bonus
    from public.points_ledger as bonus
    where bonus.bonus_of = new.reversal_of
      and bonus.source_type = 'level_bonus';

    if found then
      insert into public.points_ledger (
        user_id,
        delta,
        status,
        source_type,
        reversal_of,
        reversal_correction_request_id,
        occurred_at
      ) values (
        v_bonus.user_id,
        -v_bonus.delta,
        'awarded',
        'reversal',
        v_bonus.id,
        new.reversal_correction_request_id,
        new.occurred_at
      )
      on conflict (reversal_of) where reversal_of is not null do nothing;
    end if;
  end if;

  return null;
end;
$$;

-- P2：取消报错推翻原资料后的自动事后倒扣；历史 reversal 流水原样保留。
create or replace function private_db2.append_overturned_contribution_reversals()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  return new;
end;
$$;

-- P2：取消上月榜首 Lv4 临时体验资格的新授予；历史记录仅按期补记 reclaimed_at 保留审计。
create or replace function private_db2.active_monthly_lv4_experience_id(
  p_user_id uuid,
  p_at timestamptz default pg_catalog.now()
)
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  select null::bigint;
$$;

create or replace function private_db2.refresh_monthly_lv4_experiences(
  p_run_at timestamptz default pg_catalog.now()
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_reclaimed_count integer := 0;
begin
  if p_run_at is null then
    raise exception using errcode = '22023', message = '刷新时间不能为空';
  end if;

  update private_db2.monthly_lv4_experience_terms as term
  set reclaimed_at = p_run_at
  where term.reclaimed_at is null
    and term.scheduled_end_at <= p_run_at;
  get diagnostics v_reclaimed_count = row_count;

  return pg_catalog.jsonb_build_object(
    'status', 'disabled_by_p2',
    'granted_count', 0,
    'reclaimed_count', v_reclaimed_count,
    'active_count', 0
  );
end;
$$;

revoke all on function private_db2.prepare_points_ledger_entry() from public, anon, authenticated, service_role;
revoke all on function private_db2.append_level_bonus_or_reversal() from public, anon, authenticated, service_role;
revoke all on function private_db2.append_overturned_contribution_reversals() from public, anon, authenticated, service_role;
revoke all on function private_db2.active_monthly_lv4_experience_id(uuid, timestamptz) from public, anon, authenticated, service_role;
revoke all on function private_db2.refresh_monthly_lv4_experiences(timestamptz) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- 4. 极简化月度管理员自动产生（上月积分前 5、无 Lv2/5 次行为门槛、无顺延补位）
-- ---------------------------------------------------------------------

create or replace function private_db2.fill_monthly_admin_vacancies(
  p_service_month date
)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_starts_at timestamptz := p_service_month::timestamp at time zone 'Asia/Shanghai';
  v_ends_at timestamptz := (p_service_month + interval '1 month')::timestamp at time zone 'Asia/Shanghai';
  v_already_initialized boolean;
  v_inserted integer := 0;
begin
  -- P2：只在当月尚未初始化月度管理员席位时一次性授予前 5 名；月中罢免/撤销不自动顺延补位。
  select exists (
    select 1
    from public.admin_terms as term
    where term.source = 'monthly'
      and term.service_month = p_service_month
  ) into v_already_initialized;

  if v_already_initialized then
    return 0;
  end if;

  insert into public.admin_terms (
    user_id,
    source,
    service_month,
    source_month,
    candidate_order,
    frozen_points,
    qualifying_action_count,
    reason,
    starts_at,
    scheduled_end_at,
    status
  )
  select
    candidate.user_id,
    'monthly',
    candidate.service_month,
    candidate.source_month,
    candidate.candidate_order,
    candidate.frozen_points,
    candidate.qualifying_action_count,
    'P2 月度积分榜前 5 自动授予管理员',
    v_starts_at,
    v_ends_at,
    'active'
  from private_db2.admin_rotation_candidates as candidate
  where candidate.service_month = p_service_month
    and candidate.eligibility_status = 'eligible'
    and candidate.user_id is not null
  order by candidate.candidate_order
  limit 5
  on conflict (service_month, user_id) where source = 'monthly' do nothing;

  get diagnostics v_inserted = row_count;
  return v_inserted;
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
      case when ranked.account_exists
        and ranked.points > 0
        and ranked.action_count >= 1
        and not (coalesce(ranked.role_level, 0) = 2 or ranked.role = 'super_admin')
        and not ranked.has_term and not ranked.excluded
        then 'eligible' else 'skipped' end,
      case
        when not ranked.account_exists then '账号已注销'
        when ranked.points <= 0 or ranked.action_count < 1 then '上月无有效贡献'
        when coalesce(ranked.role_level, 0) = 2 or ranked.role = 'super_admin' then '站长不占月度管理员席位'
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

create or replace function private_db2.homepage_monthly_thanks()
returns table (
  month_start date,
  display_order integer,
  display_name text
)
language sql
stable
security definer
set search_path = ''
as $$
  with target_month as (
    select
      pg_catalog.date_trunc(
        'month',
        pg_catalog.timezone('Asia/Shanghai', pg_catalog.now())
      )::date as service_month
  ), eligible as (
    select
      candidate.source_month as month_start,
      candidate.user_id,
      pg_catalog.row_number() over (
        order by candidate.candidate_order
      )::integer as display_order
    from private_db2.admin_rotation_candidates as candidate
    join target_month
      on target_month.service_month = candidate.service_month
    join auth.users as account
      on account.id = candidate.user_id
    where candidate.source_month = (
      target_month.service_month - interval '1 month'
    )::date
      and candidate.frozen_points > 0
      and candidate.qualifying_action_count >= 1
    order by candidate.candidate_order
    limit 10
  )
  select
    eligible.month_start,
    eligible.display_order,
    case
      when nullif(pg_catalog.btrim(profile.username), '') is not null
        then pg_catalog.btrim(profile.username)
      else '匿名搭配师-' || pg_catalog.upper(
        pg_catalog.substr(pg_catalog.md5(eligible.user_id::text), 1, 8)
      )
    end as display_name
  from eligible
  left join public.profiles as profile
    on profile.id = eligible.user_id
  order by eligible.display_order;
$$;

revoke all on function private_db2.fill_monthly_admin_vacancies(date) from public, anon, authenticated, service_role;
revoke all on function private_db2.rotate_monthly_admins_if_due(timestamptz) from public, anon, authenticated, service_role;
revoke all on function private_db2.homepage_monthly_thanks() from public, anon, authenticated, service_role;
grant execute on function private_db2.homepage_monthly_thanks() to anon, authenticated;

-- ---------------------------------------------------------------------
-- 5. 改造报错提交：截图改为可选、新报错直接进统一待核对大厅
-- ---------------------------------------------------------------------

alter table public.correction_requests
  drop constraint if exists correction_requests_review_shape_check;

alter table public.correction_requests
  add constraint correction_requests_review_shape_check
    check (
      (
        status = 'pending'
        and reviewed_by is null
        and reviewed_at is null
        and resolution_note is null
      )
      or (
        status in ('converted_to_re_review', 'approved', 'rejected')
        and nullif(pg_catalog.btrim(coalesce(resolution_note, '')), '') is not null
        and (
          reviewed_at is not null
          or (
            reviewed_by is null
            and reviewed_at is null
            and source_pending_id is not null
            and re_review_item_id is not null
          )
        )
      )
      or (
        status = 'reviewing'
        and reviewed_by is not null
        and reviewed_at is not null
        and nullif(pg_catalog.btrim(coalesce(resolution_note, '')), '') is not null
      )
    );

create or replace function private.can_read_correction_evidence(
  p_path text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.correction_requests as request
    left join public.re_review_items as item
      on item.id = request.re_review_item_id
    where request.evidence_image_path = p_path
      and (
        request.reported_by = (select auth.uid())
        or public.is_super_admin()
        or private_db2.is_effective_ordinary_admin((select auth.uid()), pg_catalog.now())
        or (
          (select auth.uid()) is not null
          and coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'false'
          and request.status = 'pending'
          and request.reported_by is distinct from (select auth.uid())
        )
        or (
          (select auth.uid()) is not null
          and item.reason in ('missing_suit', 'field_conflict', 'field_missing', 'correction')
          and item.status in ('pending', 'voting', 'failed')
          and item.submitted_by is distinct from (select auth.uid())
        )
      )
  );
$$;

revoke all on function private.can_read_correction_evidence(text)
  from public, anon, authenticated, service_role;
grant execute on function private.can_read_correction_evidence(text)
  to authenticated, service_role;

-- 内部核心：保存待核对报错（P2 不再强制转旧陪审团，直接 status = 'pending' 进入统一大厅）
create or replace function public.submit_correction_request(
  p_clothes_id varchar,
  p_reason text,
  p_proposed_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_clothes public.clothes%rowtype;
  v_field_key text;
  v_field_count integer;
  v_proposed_value jsonb;
  v_reason text := pg_catalog.btrim(coalesce(p_reason, ''));
  v_existing public.correction_requests%rowtype;
  v_request public.correction_requests%rowtype;
  v_block_key text;
begin
  if v_user_id is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '需要登录后才能提交图鉴报错';
  end if;

  if nullif(pg_catalog.btrim(coalesce(p_clothes_id, '')), '') is null then
    raise exception '请选择需要报错的正式服装';
  end if;

  if pg_catalog.char_length(v_reason) < 10 then
    v_reason := '用户提交正式图鉴纠错建议：' || coalesce(nullif(v_reason, ''), '核对游戏内图鉴数据');
  end if;
  if pg_catalog.char_length(v_reason) > 1000 then
    raise exception '说明长度不能超过 1000 个字';
  end if;

  if pg_catalog.jsonb_typeof(p_proposed_patch) is distinct from 'object' then
    raise exception '建议内容必须是字段对象';
  end if;

  select pg_catalog.count(*)::integer, pg_catalog.min(key)
    into v_field_count, v_field_key
  from pg_catalog.jsonb_object_keys(p_proposed_patch) as proposed(key);

  if v_field_count <> 1
    or v_field_key not in ('name', 'game_id', 'category', 'stars', 'scores', 'suit', 'tags') then
    raise exception '每次请选择一个明确的问题字段';
  end if;

  v_proposed_value := p_proposed_patch->v_field_key;
  if not public.correction_proposed_value_is_valid(v_field_key, v_proposed_value) then
    raise exception '建议修改内容格式不合法，请检查后重试';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      'correction_request|' || v_user_id::text || '|' || pg_catalog.btrim(p_clothes_id) || '|' || v_field_key,
      0
    )
  );

  select clothes.*
    into v_clothes
  from public.clothes as clothes
  where clothes.id = pg_catalog.btrim(p_clothes_id)
    and clothes.reverted_at is null
  for key share;

  if not found then
    raise exception '正式图鉴中找不到这件服装，请刷新图鉴后重试';
  end if;

  v_block_key := 'correction_field:' || v_clothes.id || ':' || v_field_key || ':' || pg_catalog.md5(p_proposed_patch::text);
  if exists (
    select 1
    from public.unified_permanent_blocks as blk
    where blk.target_type = 'correction'
      and blk.target_key = v_block_key
      and blk.status = 'executed'
  ) then
    raise exception using errcode = '42501', message = '该修改建议已被永久关闭，不能重复提交';
  end if;

  select request.*
    into v_existing
  from public.correction_requests as request
  where request.clothes_id = v_clothes.id
    and request.reported_by = v_user_id
    and request.field_key = v_field_key
    and request.status in ('pending', 'reviewing')
  order by request.created_at, request.id
  limit 1
  for update;

  if found then
    if v_existing.proposed_patch is not distinct from p_proposed_patch then
      return pg_catalog.jsonb_build_object(
        'request_id', v_existing.id,
        'status', v_existing.status,
        'idempotent', true
      );
    end if;

    raise exception '这件服装的同一字段已有待处理报错，请等待处理完成后再提交';
  end if;

  insert into public.correction_requests (
    clothes_id,
    reported_by,
    field_key,
    reason,
    proposed_patch,
    clothes_snapshot,
    status
  )
  values (
    v_clothes.id,
    v_user_id,
    v_field_key,
    v_reason,
    p_proposed_patch,
    pg_catalog.jsonb_build_object(
      'id', v_clothes.id,
      'name', v_clothes.name,
      'game_id', v_clothes.game_id,
      'category', v_clothes.category,
      'stars', v_clothes.stars,
      'scores', v_clothes.scores,
      'suit_id', v_clothes.suit_id,
      'temp_suit_name', v_clothes.temp_suit_name,
      'tags', v_clothes.tags
    ),
    'pending'
  )
  returning * into v_request;

  return pg_catalog.jsonb_build_object(
    'request_id', v_request.id,
    'status', v_request.status,
    'idempotent', false
  );
end;
$$;

revoke all on function public.submit_correction_request(varchar, text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.submit_correction_request(varchar, text, jsonb)
  to service_role;

drop function if exists public.submit_correction_request_with_evidence(varchar, jsonb, text);

create or replace function public.submit_correction_request_with_evidence(
  p_clothes_id varchar,
  p_proposed_patch jsonb,
  p_evidence_image_path text default null,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_path text := nullif(pg_catalog.lower(pg_catalog.btrim(coalesce(p_evidence_image_path, ''))), '');
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_result jsonb;
  v_request_id uuid;
begin
  if v_user_id is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '需要登录后才能提交图鉴报错';
  end if;

  if v_path is not null then
    if v_path !~ (
      '^' || v_user_id::text
      || '/[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$'
    ) then
      raise exception '请上传本人目录中的游戏内图鉴图片';
    end if;

    if not exists (
      select 1
      from storage.objects as object
      where object.bucket_id = 'correction-evidence'
        and object.name = v_path
        and object.owner_id = v_user_id::text
        and pg_catalog.lower(coalesce(object.metadata->>'mimetype', ''))
          in ('image/jpeg', 'image/png', 'image/webp')
    ) then
      raise exception '未找到已上传的游戏内图鉴图片，请重新选择图片';
    end if;
  end if;

  v_result := public.submit_correction_request(
    p_clothes_id,
    coalesce(
      v_reason,
      case when v_path is not null then '已上传游戏内图鉴图片作为本次报错的核对依据'
        else '用户提交正式图鉴纠错建议（未附截图）' end
    ),
    p_proposed_patch
  );
  v_request_id := (v_result->>'request_id')::uuid;

  if v_path is not null then
    update public.correction_requests as request
    set
      evidence_image_path = v_path,
      updated_at = pg_catalog.now()
    where request.id = v_request_id
      and request.reported_by = v_user_id
      and (
        request.evidence_image_path is null
        or request.evidence_image_path = v_path
      );

    if not found then
      raise exception '这条报错已经绑定了另一张图鉴图片，不能更换';
    end if;
  end if;

  return v_result || pg_catalog.jsonb_build_object(
    'evidence_image_path', v_path
  );
end;
$$;

revoke all on function public.submit_correction_request_with_evidence(varchar, jsonb, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.submit_correction_request_with_evidence(varchar, jsonb, text, text)
  to authenticated, service_role;

-- ---------------------------------------------------------------------
-- 6. 改造新部件与新套装提交：3 人一致自动入库（+10 分，含纯散件）
-- ---------------------------------------------------------------------

create or replace function public.submit_clothing_contribution(
  p_name text,
  p_game_id text,
  p_category text,
  p_stars integer,
  p_scores jsonb,
  p_suit_id uuid default null,
  p_temp_suit_name text default null,
  p_tags text default null,
  p_needs_suit_review boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_game_id text := pg_catalog.btrim(coalesce(p_game_id, ''));
  v_normalized_temp_suit_name text := nullif(pg_catalog.btrim(coalesce(p_temp_suit_name, '')), '');
  v_normalized_tags text := nullif(pg_catalog.btrim(coalesce(p_tags, '')), '');
  v_needs_suit_review boolean := coalesce(p_needs_suit_review, false);
  v_pending_id bigint;
  v_matching_pending_ids bigint[] := '{}';
  v_matching_count integer := 0;
  v_effective_user_ids uuid[] := '{}';
  v_effective_pending_ids bigint[] := '{}';
  v_effective_created_ats timestamptz[] := '{}';
  v_effective_contributor_count integer := 0;
  v_clothes_id text;
  v_existing_clothes public.clothes%rowtype;
  v_clothes_exists boolean := false;
  v_event_hash text;
  v_event_id uuid;
  v_contribution_id uuid;
  v_contribution_count integer := 0;
  v_points_count integer := 0;
  v_wardrobe_count integer := 0;
  v_approved_pending_count integer := 0;
  v_existing_event_count integer := 0;
  v_matching_contribution_count integer := 0;
  v_matching_points_count integer := 0;
  v_matching_wardrobe_count integer := 0;
  v_re_review_item_id uuid := null;
  v_index integer;
  v_block_key text;
begin
  if v_user_id is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '需要登录后才能提交图鉴申请';
  end if;

  if nullif(pg_catalog.btrim(coalesce(p_name, '')), '') is null then
    raise exception '服装名称不能为空';
  end if;
  if nullif(pg_catalog.btrim(coalesce(p_category, '')), '') is null then
    raise exception '分类部位不能为空';
  end if;
  if nullif(v_game_id, '') is null then
    raise exception '短编号不能为空';
  end if;
  if v_game_id !~ '^[0-9]+$' then
    raise exception '短编号只允许填写数字';
  end if;
  if p_stars is null then
    raise exception '星级不能为空';
  end if;
  if p_scores is null then
    raise exception '属性分值不能为空';
  end if;
  if v_needs_suit_review and (p_suit_id is not null or v_normalized_temp_suit_name is not null) then
    raise exception '选择“所属套装待确认”时，不能同时填写已有套装或新套装名称';
  end if;

  v_block_key := 'clothes_key:' || pg_catalog.btrim(p_category) || ':' || v_game_id || ':' || pg_catalog.btrim(p_name);
  if exists (
    select 1
    from public.unified_permanent_blocks as blk
    where blk.target_type in ('clothes_new', 'clothes_complete')
      and blk.target_key = v_block_key
      and blk.status = 'executed'
  ) then
    raise exception using errcode = '42501', message = '该服装申请已被永久关闭，不能重复提交';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('db5|category_game|' || p_category || '|' || v_game_id, 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('db5|name_category|' || p_name || '|' || p_category, 0)
  );

  select clothes.*
    into v_existing_clothes
  from public.clothes as clothes
  where clothes.reverted_at is null
    and clothes.category is not distinct from p_category
    and pg_catalog.btrim(coalesce(clothes.game_id, '')) = v_game_id
  order by clothes.id
  limit 1
  for update;

  v_clothes_exists := found;

  if not v_clothes_exists then
    select clothes.*
      into v_existing_clothes
    from public.clothes as clothes
    where clothes.reverted_at is null
      and clothes.name is not distinct from p_name
      and clothes.category is not distinct from p_category
    order by clothes.id
    limit 1
    for update;

    v_clothes_exists := found;
  end if;

  if v_clothes_exists then
    if v_existing_clothes.name is distinct from p_name
      or v_existing_clothes.category is distinct from p_category
      or pg_catalog.btrim(coalesce(v_existing_clothes.game_id, '')) is distinct from v_game_id
      or pg_catalog.btrim(coalesce(v_existing_clothes.stars, '')) is distinct from p_stars::text
      or v_existing_clothes.scores is distinct from p_scores
      or v_existing_clothes.suit_id is distinct from p_suit_id
      or nullif(pg_catalog.btrim(coalesce(v_existing_clothes.temp_suit_name, '')), '')
        is distinct from v_normalized_temp_suit_name
      or nullif(pg_catalog.btrim(coalesce(v_existing_clothes.tags, '')), '')
        is distinct from v_normalized_tags then
      -- 若正式库已有但为空字段补全场景，允许进入 pending_clothes 等待 3 人确认或管理员通过
      if (v_existing_clothes.suit_id is null and p_suit_id is not null)
        or (nullif(pg_catalog.btrim(coalesce(v_existing_clothes.tags, '')), '') is null and v_normalized_tags is not null)
        or (nullif(pg_catalog.btrim(coalesce(v_existing_clothes.stars, '')), '') is null and p_stars is not null)
        or (v_existing_clothes.scores is null and p_scores is not null) then
        insert into public.pending_clothes (
          name, game_id, category, stars, scores, suit_id, temp_suit_name,
          tags, submitted_by, status, needs_suit_review
        ) values (
          p_name, v_game_id, p_category, p_stars, p_scores, p_suit_id,
          p_temp_suit_name, p_tags, v_user_id, 'pending', v_needs_suit_review
        ) returning id into v_pending_id;

        return pg_catalog.jsonb_build_object(
          'auto_approved', false,
          'pending_id', v_pending_id
        );
      end if;

      raise exception '正式库已存在同分类短编号或同名记录，如需修改请使用图鉴报错功能';
    end if;

    -- 幂等重放检测（3~5 位有效提交者）
    select
      coalesce(pg_catalog.array_agg(pending.id order by pending.id), '{}'::bigint[]),
      pg_catalog.count(*)::integer
      into v_matching_pending_ids, v_matching_count
    from public.pending_clothes as pending
    where pending.status = 'approved'
      and pending.needs_suit_review = v_needs_suit_review
      and pending.name is not distinct from p_name
      and pending.category is not distinct from p_category
      and pg_catalog.btrim(coalesce(pending.game_id, '')) = v_game_id
      and pending.stars is not distinct from p_stars
      and pending.scores is not distinct from p_scores
      and pending.suit_id is not distinct from p_suit_id
      and nullif(pg_catalog.btrim(coalesce(pending.temp_suit_name, '')), '')
        is not distinct from v_normalized_temp_suit_name
      and nullif(pg_catalog.btrim(coalesce(pending.tags, '')), '')
        is not distinct from v_normalized_tags;

    with earliest_per_user as (
      select distinct on (pending.submitted_by)
        pending.submitted_by as user_id,
        pending.id as source_pending_id,
        pending.created_at as source_created_at
      from public.pending_clothes as pending
      where pending.id = any(v_matching_pending_ids)
        and pending.submitted_by is not null
      order by pending.submitted_by, pending.created_at, pending.id
    ),
    effective_contributors as (
      select
        earliest.user_id,
        earliest.source_pending_id,
        earliest.source_created_at,
        pg_catalog.row_number() over (
          order by earliest.source_created_at, earliest.source_pending_id, earliest.user_id
        )::smallint as contribution_rank
      from earliest_per_user as earliest
      order by earliest.source_created_at, earliest.source_pending_id, earliest.user_id
      limit 5
    )
    select
      coalesce(pg_catalog.array_agg(effective.user_id order by effective.contribution_rank), '{}'::uuid[]),
      coalesce(pg_catalog.array_agg(effective.source_pending_id order by effective.contribution_rank), '{}'::bigint[]),
      coalesce(pg_catalog.array_agg(effective.source_created_at order by effective.contribution_rank), '{}'::timestamptz[])
      into v_effective_user_ids, v_effective_pending_ids, v_effective_created_ats
    from effective_contributors as effective;

    v_effective_contributor_count := pg_catalog.cardinality(v_effective_user_ids);

    if v_effective_contributor_count >= 3 then
      v_event_hash := pg_catalog.md5(
        'auto_entry|' || v_existing_clothes.id || '|'
        || pg_catalog.array_to_string(v_matching_pending_ids, ',')
      );
      v_event_id := (
        pg_catalog.substr(v_event_hash, 1, 8) || '-'
        || pg_catalog.substr(v_event_hash, 9, 4) || '-'
        || pg_catalog.substr(v_event_hash, 13, 4) || '-'
        || pg_catalog.substr(v_event_hash, 17, 4) || '-'
        || pg_catalog.substr(v_event_hash, 21, 12)
      )::uuid;

      select pg_catalog.count(*)::integer into v_existing_event_count
      from public.clothing_contributions as contribution
      where contribution.event_id = v_event_id;

      if v_existing_event_count = v_effective_contributor_count then
        return pg_catalog.jsonb_build_object(
          'auto_approved', true,
          'clothes_id', v_existing_clothes.id,
          'matched_pending_count', v_matching_count,
          'wardrobe_updated_count', v_effective_contributor_count,
          're_review_item_id', v_re_review_item_id
        );
      end if;
    end if;

    raise exception '正式库已存在该服装，请刷新页面后使用现有图鉴条目';
  end if;

  -- 同用户相同 pending 幂等返回
  select pending.id into v_pending_id
  from public.pending_clothes as pending
  where pending.status = 'pending'
    and pending.submitted_by = v_user_id
    and pending.needs_suit_review = v_needs_suit_review
    and pending.name is not distinct from p_name
    and pending.category is not distinct from p_category
    and pg_catalog.btrim(coalesce(pending.game_id, '')) = v_game_id
    and pending.stars is not distinct from p_stars
    and pending.scores is not distinct from p_scores
    and pending.suit_id is not distinct from p_suit_id
    and nullif(pg_catalog.btrim(coalesce(pending.temp_suit_name, '')), '')
      is not distinct from v_normalized_temp_suit_name
    and nullif(pg_catalog.btrim(coalesce(pending.tags, '')), '')
      is not distinct from v_normalized_tags
  order by pending.created_at, pending.id
  limit 1
  for update;

  if found then
    return pg_catalog.jsonb_build_object(
      'auto_approved', false,
      'pending_id', v_pending_id
    );
  end if;

  insert into public.pending_clothes (
    name, game_id, category, stars, scores, suit_id, temp_suit_name,
    tags, submitted_by, status, needs_suit_review
  ) values (
    p_name, v_game_id, p_category, p_stars, p_scores, p_suit_id,
    p_temp_suit_name, p_tags, v_user_id, 'pending', v_needs_suit_review
  ) returning id into v_pending_id;

  if p_suit_id is null and v_normalized_temp_suit_name is not null then
    if not exists (
      select 1 from public.pending_suits as ps
      where ps.name = v_normalized_temp_suit_name
        and ps.submitted_by = v_user_id
        and ps.status = 'pending'
    ) then
      insert into public.pending_suits (name, submitted_by, status)
      values (v_normalized_temp_suit_name, v_user_id, 'pending');
    end if;
  end if;

  -- 聚合所有一致的 pending（P2：3 位不同用户一致提交即自动入库，包括纯散件）
  perform pending.id
  from public.pending_clothes as pending
  where pending.status = 'pending'
    and pending.needs_suit_review = v_needs_suit_review
    and pending.name is not distinct from p_name
    and pending.category is not distinct from p_category
    and pg_catalog.btrim(coalesce(pending.game_id, '')) = v_game_id
    and pending.stars is not distinct from p_stars
    and pending.scores is not distinct from p_scores
    and pending.suit_id is not distinct from p_suit_id
    and nullif(pg_catalog.btrim(coalesce(pending.temp_suit_name, '')), '')
      is not distinct from v_normalized_temp_suit_name
    and nullif(pg_catalog.btrim(coalesce(pending.tags, '')), '')
      is not distinct from v_normalized_tags
  order by pending.id
  for update;

  select
    coalesce(pg_catalog.array_agg(pending.id order by pending.id), '{}'::bigint[]),
    pg_catalog.count(*)::integer
    into v_matching_pending_ids, v_matching_count
  from public.pending_clothes as pending
  where pending.status = 'pending'
    and pending.needs_suit_review = v_needs_suit_review
    and pending.name is not distinct from p_name
    and pending.category is not distinct from p_category
    and pg_catalog.btrim(coalesce(pending.game_id, '')) = v_game_id
    and pending.stars is not distinct from p_stars
    and pending.scores is not distinct from p_scores
    and pending.suit_id is not distinct from p_suit_id
    and nullif(pg_catalog.btrim(coalesce(pending.temp_suit_name, '')), '')
      is not distinct from v_normalized_temp_suit_name
    and nullif(pg_catalog.btrim(coalesce(pending.tags, '')), '')
      is not distinct from v_normalized_tags;

  with earliest_per_user as (
    select distinct on (pending.submitted_by)
      pending.submitted_by as user_id,
      pending.id as source_pending_id,
      pending.created_at as source_created_at
    from public.pending_clothes as pending
    where pending.id = any(v_matching_pending_ids)
      and pending.submitted_by is not null
    order by pending.submitted_by, pending.created_at, pending.id
  ),
  effective_contributors as (
    select
      earliest.user_id,
      earliest.source_pending_id,
      earliest.source_created_at,
      pg_catalog.row_number() over (
        order by earliest.source_created_at, earliest.source_pending_id, earliest.user_id
      )::smallint as contribution_rank
    from earliest_per_user as earliest
    order by earliest.source_created_at, earliest.source_pending_id, earliest.user_id
    limit 5
  )
  select
    coalesce(pg_catalog.array_agg(effective.user_id order by effective.contribution_rank), '{}'::uuid[]),
    coalesce(pg_catalog.array_agg(effective.source_pending_id order by effective.contribution_rank), '{}'::bigint[]),
    coalesce(pg_catalog.array_agg(effective.source_created_at order by effective.contribution_rank), '{}'::timestamptz[])
    into v_effective_user_ids, v_effective_pending_ids, v_effective_created_ats
  from effective_contributors as effective;

  v_effective_contributor_count := pg_catalog.cardinality(v_effective_user_ids);

  if v_effective_contributor_count < 3 then
    return pg_catalog.jsonb_build_object(
      'auto_approved', false,
      'pending_id', v_pending_id,
      'confirmed_count', v_effective_contributor_count,
      'required_count', 3
    );
  end if;

  v_clothes_id := 'custom_' || pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '');
  v_event_hash := pg_catalog.md5(
    'auto_entry|' || v_clothes_id || '|'
    || pg_catalog.array_to_string(v_matching_pending_ids, ',')
  );
  v_event_id := (
    pg_catalog.substr(v_event_hash, 1, 8) || '-'
    || pg_catalog.substr(v_event_hash, 9, 4) || '-'
    || pg_catalog.substr(v_event_hash, 13, 4) || '-'
    || pg_catalog.substr(v_event_hash, 17, 4) || '-'
    || pg_catalog.substr(v_event_hash, 21, 12)
  )::uuid;

  insert into public.clothes (
    id, name, game_id, category, stars, scores, suit_id, temp_suit_name, tags
  ) values (
    v_clothes_id, p_name, v_game_id, p_category, p_stars::text,
    p_scores, p_suit_id, p_temp_suit_name, p_tags
  );

  if v_needs_suit_review then
    v_re_review_item_id := public.ensure_missing_suit_re_review_item(
      v_clothes_id, v_matching_pending_ids, true
    );
  end if;

  for v_index in 1..v_effective_contributor_count loop
    insert into public.clothing_contributions (
      event_id, clothes_id, user_id, source_pending_id,
      contribution_type, contribution_rank, source_created_at
    ) values (
      v_event_id, v_clothes_id, v_effective_user_ids[v_index],
      v_effective_pending_ids[v_index], 'auto_entry',
      v_index::smallint, v_effective_created_ats[v_index]
    ) returning id into v_contribution_id;

    v_contribution_count := v_contribution_count + 1;

    insert into public.points_ledger (
      user_id, delta, status, source_type, source_id
    ) values (
      v_effective_user_ids[v_index], 10, 'awarded', 'clothing_contribution', v_contribution_id
    );

    v_points_count := v_points_count + 1;
  end loop;

  v_wardrobe_count := public.add_clothes_to_submitter_wardrobes(
    v_effective_user_ids, v_clothes_id
  );

  if v_contribution_count <> v_effective_contributor_count
    or v_points_count <> v_effective_contributor_count
    or v_wardrobe_count <> v_effective_contributor_count then
    raise exception '贡献、积分或衣柜写回数量异常，已回滚本次自动入库';
  end if;

  update public.pending_clothes
  set status = 'approved'
  where id = any(v_matching_pending_ids) and status = 'pending';

  get diagnostics v_approved_pending_count = row_count;
  if v_approved_pending_count <> v_matching_count then
    raise exception 'pending 通过数量异常，已回滚本次自动入库';
  end if;

  insert into public.unified_review_actions (
    target_type, target_key, target_title, action, actor_user_id, actor_role,
    reason, before_snapshot, after_snapshot
  ) values (
    'clothes_new',
    'clothes_pending:' || v_matching_pending_ids[1]::text,
    p_name,
    'approve',
    v_user_id,
    'auto',
    '3 位不同用户提交一致自动入库',
    pg_catalog.jsonb_build_object('pending_ids', v_matching_pending_ids),
    pg_catalog.jsonb_build_object('clothes_id', v_clothes_id, 'pending_ids', v_matching_pending_ids)
  );

  -- 结算此前对首位 pending 点过“核对无误”的普通用户 +2 分
  insert into public.points_ledger (
    user_id, delta, status, source_type, review_check_id
  )
  select chk.user_id, 2, 'awarded', 'review_check', chk.id
  from public.unified_review_checks as chk
  where chk.target_type = 'clothes_new'
    and chk.target_key = 'clothes_pending:' || v_matching_pending_ids[1]::text
    and chk.verdict = 'confirm'
    and not (chk.user_id = any(v_effective_user_ids))
  on conflict (review_check_id) where review_check_id is not null do nothing;

  return pg_catalog.jsonb_build_object(
    'auto_approved', true,
    'clothes_id', v_clothes_id,
    'matched_pending_count', v_approved_pending_count,
    'wardrobe_updated_count', v_wardrobe_count,
    're_review_item_id', v_re_review_item_id
  );
end;
$$;

revoke all on function public.submit_clothing_contribution(
  text, text, text, integer, jsonb, uuid, text, text, boolean
) from public, anon, authenticated, service_role;
grant execute on function public.submit_clothing_contribution(
  text, text, text, integer, jsonb, uuid, text, text, boolean
) to authenticated, service_role;

create or replace function public.submit_suit_contribution(
  p_name text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_name text := pg_catalog.btrim(coalesce(p_name, ''));
  v_target_key text;
  v_pending_id uuid;
  v_suit_id uuid;
  v_matching_ids uuid[] := '{}';
  v_distinct_users uuid[] := '{}';
  v_effective_ids uuid[] := '{}';
  v_effective_users uuid[] := '{}';
  v_effective_count integer := 0;
  v_index integer;
begin
  if v_user_id is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '需要登录后才能提交新套装';
  end if;

  if v_name = '' or pg_catalog.char_length(v_name) > 100 then
    raise exception using errcode = '22023', message = '套装名称长度需在 1 到 100 字之间';
  end if;

  v_target_key := 'suit:' || v_name;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('p2:suit:' || v_name, 0)
  );

  if exists (
    select 1 from public.unified_permanent_blocks as blk
    where blk.target_type = 'suit_new'
      and blk.target_key = v_target_key
      and blk.status = 'executed'
  ) then
    raise exception using errcode = '42501', message = '该套装申请已被永久关闭，不能重复提交';
  end if;

  select suit.id into v_suit_id
  from public.suits as suit
  where suit.name = v_name and suit.reverted_at is null
  limit 1;

  if found then
    return pg_catalog.jsonb_build_object(
      'auto_approved', true,
      'already_exists', true,
      'suit_id', v_suit_id,
      'name', v_name
    );
  end if;

  select pending.id into v_pending_id
  from public.pending_suits as pending
  where pending.name = v_name
    and pending.submitted_by = v_user_id
    and pending.status = 'pending'
  limit 1
  for update;

  if not found then
    insert into public.pending_suits (name, submitted_by, status)
    values (v_name, v_user_id, 'pending')
    returning id into v_pending_id;
  end if;

  select
    coalesce(pg_catalog.array_agg(pending.id order by pending.created_at, pending.id), '{}'::uuid[])
    into v_matching_ids
  from public.pending_suits as pending
  where pending.name = v_name and pending.status = 'pending';

  with earliest_per_user as (
    select distinct on (pending.submitted_by)
      pending.submitted_by as user_id,
      pending.id as pending_id,
      pending.created_at
    from public.pending_suits as pending
    where pending.id = any(v_matching_ids)
      and pending.submitted_by is not null
    order by pending.submitted_by, pending.created_at, pending.id
  ),
  top5 as (
    select user_id, pending_id
    from earliest_per_user
    order by created_at, pending_id, user_id
    limit 5
  )
  select
    coalesce(pg_catalog.array_agg(user_id), '{}'::uuid[]),
    coalesce(pg_catalog.array_agg(pending_id), '{}'::uuid[])
    into v_effective_users, v_effective_ids
  from top5;

  v_effective_count := pg_catalog.cardinality(v_effective_users);

  if v_effective_count < 3 then
    return pg_catalog.jsonb_build_object(
      'auto_approved', false,
      'pending_id', v_pending_id,
      'name', v_name,
      'confirmed_count', v_effective_count,
      'required_count', 3
    );
  end if;

  insert into public.suits (name)
  values (v_name)
  returning id into v_suit_id;

  update public.pending_suits
  set status = 'approved'
  where id = any(v_matching_ids) and status = 'pending';

  for v_index in 1..v_effective_count loop
    insert into public.points_ledger (
      user_id, delta, status, source_type, pending_suit_id
    ) values (
      v_effective_users[v_index], 10, 'awarded', 'suit_contribution', v_effective_ids[v_index]
    )
    on conflict (pending_suit_id) where pending_suit_id is not null do nothing;
  end loop;

  insert into public.unified_review_actions (
    target_type, target_key, target_title, action, actor_user_id, actor_role,
    reason, before_snapshot, after_snapshot
  ) values (
    'suit_new',
    v_target_key,
    v_name,
    'approve',
    v_user_id,
    'auto',
    '3 位不同用户提交同名套装自动入库',
    pg_catalog.jsonb_build_object('pending_suit_ids', v_matching_ids),
    pg_catalog.jsonb_build_object('suit_id', v_suit_id, 'name', v_name, 'pending_suit_ids', v_matching_ids)
  );

  insert into public.points_ledger (
    user_id, delta, status, source_type, review_check_id
  )
  select chk.user_id, 2, 'awarded', 'review_check', chk.id
  from public.unified_review_checks as chk
  where chk.target_type = 'suit_new'
    and chk.target_key = v_target_key
    and chk.verdict = 'confirm'
    and not (chk.user_id = any(v_effective_users))
  on conflict (review_check_id) where review_check_id is not null do nothing;

  return pg_catalog.jsonb_build_object(
    'auto_approved', true,
    'suit_id', v_suit_id,
    'name', v_name,
    'matched_pending_count', pg_catalog.cardinality(v_matching_ids)
  );
end;
$$;

revoke all on function public.submit_suit_contribution(text) from public, anon, authenticated, service_role;
grant execute on function public.submit_suit_contribution(text) to authenticated, service_role;

-- ---------------------------------------------------------------------
-- 7. 内部统一执行 helper（通过 / 退回，四类事项统一原子落库、记账与留痕）
-- ---------------------------------------------------------------------

create or replace function private_db2.p2_execute_approval(
  p_target_type text,
  p_target_key text,
  p_actor_user_id uuid,
  p_actor_role text,
  p_admin_term_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_rep_pending_id bigint;
  v_rep public.pending_clothes%rowtype;
  v_existing_clothes public.clothes%rowtype;
  v_matching_pending_ids bigint[] := '{}';
  v_effective_user_ids uuid[] := '{}';
  v_effective_pending_ids bigint[] := '{}';
  v_effective_created_ats timestamptz[] := '{}';
  v_effective_count integer := 0;
  v_clothes_id text;
  v_event_hash text;
  v_event_id uuid;
  v_contribution_id uuid;
  v_action_id uuid;
  v_index integer;
  v_suit_name text;
  v_suit_id uuid;
  v_matching_suit_ids uuid[] := '{}';
  v_effective_suit_ids uuid[] := '{}';
  v_req_id uuid;
  v_req public.correction_requests%rowtype;
  v_proposed_val jsonb;
  v_accepted_val jsonb;
  v_before_clothes jsonb;
  v_after_clothes jsonb;
  v_new_suit_id uuid;
  v_target_title text;
  v_re_review_item_id uuid := null;
  v_new_name text;
  v_new_category text;
  v_new_game_id text;
  v_new_stars text;
  v_new_scores jsonb;
  v_new_tags text;
  v_new_temp_suit text;
begin
  if p_target_type in ('clothes_new', 'clothes_complete') then
    v_rep_pending_id := pg_catalog.replace(p_target_key, 'clothes_pending:', '')::bigint;

    select p.* into v_rep
    from public.pending_clothes as p
    where p.id = v_rep_pending_id and p.status = 'pending'
    for update;

    if not found then
      raise exception using errcode = 'P0002', message = '该待审核服装已处理或不存在';
    end if;

    v_target_title := coalesce(v_rep.name, '未命名服装');

    select coalesce(pg_catalog.array_agg(p.id order by p.id), '{}'::bigint[])
      into v_matching_pending_ids
    from public.pending_clothes as p
    where p.status = 'pending'
      and p.needs_suit_review = v_rep.needs_suit_review
      and p.name is not distinct from v_rep.name
      and p.category is not distinct from v_rep.category
      and pg_catalog.btrim(coalesce(p.game_id, '')) = pg_catalog.btrim(coalesce(v_rep.game_id, ''))
      and p.stars is not distinct from v_rep.stars
      and p.scores is not distinct from v_rep.scores
      and p.suit_id is not distinct from v_rep.suit_id
      and nullif(pg_catalog.btrim(coalesce(p.temp_suit_name, '')), '')
        is not distinct from nullif(pg_catalog.btrim(coalesce(v_rep.temp_suit_name, '')), '')
      and nullif(pg_catalog.btrim(coalesce(p.tags, '')), '')
        is not distinct from nullif(pg_catalog.btrim(coalesce(v_rep.tags, '')), '');

    with earliest_per_user as (
      select distinct on (p.submitted_by)
        p.submitted_by as user_id,
        p.id as source_pending_id,
        p.created_at as source_created_at
      from public.pending_clothes as p
      where p.id = any(v_matching_pending_ids)
        and p.submitted_by is not null
      order by p.submitted_by, p.created_at, p.id
    ),
    top5 as (
      select user_id, source_pending_id, source_created_at,
        pg_catalog.row_number() over (order by source_created_at, source_pending_id, user_id)::smallint as rnk
      from earliest_per_user
      order by source_created_at, source_pending_id, user_id
      limit 5
    )
    select
      coalesce(pg_catalog.array_agg(user_id order by rnk), '{}'::uuid[]),
      coalesce(pg_catalog.array_agg(source_pending_id order by rnk), '{}'::bigint[]),
      coalesce(pg_catalog.array_agg(source_created_at order by rnk), '{}'::timestamptz[])
      into v_effective_user_ids, v_effective_pending_ids, v_effective_created_ats
    from top5;

    v_effective_count := pg_catalog.cardinality(v_effective_user_ids);

    if p_target_type = 'clothes_new' then
      v_clothes_id := 'custom_' || pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '');
      insert into public.clothes (
        id, name, game_id, category, stars, scores, suit_id, temp_suit_name, tags
      ) values (
        v_clothes_id, v_rep.name, pg_catalog.btrim(v_rep.game_id), v_rep.category,
        v_rep.stars::text, v_rep.scores, v_rep.suit_id, v_rep.temp_suit_name, v_rep.tags
      );

      if v_rep.needs_suit_review then
        v_re_review_item_id := public.ensure_missing_suit_re_review_item(
          v_clothes_id, v_matching_pending_ids, true
        );
      end if;

      v_event_hash := pg_catalog.md5('p2_clothes_new|' || v_clothes_id || '|' || pg_catalog.array_to_string(v_matching_pending_ids, ','));
      v_event_id := (
        pg_catalog.substr(v_event_hash, 1, 8) || '-' || pg_catalog.substr(v_event_hash, 9, 4) || '-'
        || pg_catalog.substr(v_event_hash, 13, 4) || '-' || pg_catalog.substr(v_event_hash, 17, 4) || '-'
        || pg_catalog.substr(v_event_hash, 21, 12)
      )::uuid;

      for v_index in 1..v_effective_count loop
        insert into public.clothing_contributions (
          event_id, clothes_id, user_id, source_pending_id,
          contribution_type, contribution_rank, source_created_at
        ) values (
          v_event_id, v_clothes_id, v_effective_user_ids[v_index], v_effective_pending_ids[v_index],
          case when p_actor_role = 'auto' then 'auto_entry' else 'admin_arbitration' end,
          v_index::smallint, v_effective_created_ats[v_index]
        ) returning id into v_contribution_id;

        insert into public.points_ledger (
          user_id, delta, status, source_type, source_id
        ) values (
          v_effective_user_ids[v_index], 10, 'awarded', 'clothing_contribution', v_contribution_id
        );
      end loop;

      if v_effective_count > 0 then
        perform public.add_clothes_to_submitter_wardrobes(v_effective_user_ids, v_clothes_id);
      end if;

      update public.pending_clothes
      set status = 'approved'
      where id = any(v_matching_pending_ids) and status = 'pending';

      insert into public.unified_review_actions (
        target_type, target_key, target_title, action, actor_user_id, actor_role,
        admin_term_id, reason, before_snapshot, after_snapshot
      ) values (
        'clothes_new', p_target_key, v_target_title, 'approve', p_actor_user_id, p_actor_role,
        p_admin_term_id, coalesce(nullif(pg_catalog.btrim(coalesce(p_reason, '')), ''), '审核通过入库'),
        pg_catalog.jsonb_build_object('pending_ids', v_matching_pending_ids),
        pg_catalog.jsonb_build_object('clothes_id', v_clothes_id, 'pending_ids', v_matching_pending_ids, 're_review_item_id', v_re_review_item_id)
      ) returning id into v_action_id;

    else
      -- clothes_complete：只补全已有正式服装的空白字段
      select c.* into v_existing_clothes
      from public.clothes as c
      where c.reverted_at is null
        and (
          (c.category is not distinct from v_rep.category
            and pg_catalog.btrim(coalesce(c.game_id, '')) = pg_catalog.btrim(coalesce(v_rep.game_id, '')))
          or (c.name is not distinct from v_rep.name and c.category is not distinct from v_rep.category)
        )
      order by c.id
      limit 1
      for update;

      if not found then
        raise exception using errcode = 'P0002', message = '待补全的正式服装不存在';
      end if;

      v_before_clothes := pg_catalog.to_jsonb(v_existing_clothes);
      v_clothes_id := v_existing_clothes.id;

      update public.clothes as c
      set
        stars = coalesce(nullif(pg_catalog.btrim(coalesce(c.stars, '')), ''), v_rep.stars::text),
        scores = coalesce(c.scores, v_rep.scores),
        suit_id = coalesce(c.suit_id, v_rep.suit_id),
        temp_suit_name = coalesce(nullif(pg_catalog.btrim(coalesce(c.temp_suit_name, '')), ''), v_rep.temp_suit_name),
        tags = coalesce(nullif(pg_catalog.btrim(coalesce(c.tags, '')), ''), v_rep.tags)
      where c.id = v_clothes_id
      returning pg_catalog.to_jsonb(c) into v_after_clothes;

      v_event_hash := pg_catalog.md5('p2_clothes_complete|' || v_clothes_id || '|' || pg_catalog.array_to_string(v_matching_pending_ids, ','));
      v_event_id := (
        pg_catalog.substr(v_event_hash, 1, 8) || '-' || pg_catalog.substr(v_event_hash, 9, 4) || '-'
        || pg_catalog.substr(v_event_hash, 13, 4) || '-' || pg_catalog.substr(v_event_hash, 17, 4) || '-'
        || pg_catalog.substr(v_event_hash, 21, 12)
      )::uuid;

      for v_index in 1..v_effective_count loop
        insert into public.clothing_contributions (
          event_id, clothes_id, user_id, source_pending_id,
          contribution_type, contribution_rank, source_created_at
        ) values (
          v_event_id, v_clothes_id, v_effective_user_ids[v_index], v_effective_pending_ids[v_index],
          'existing_field_completion', v_index::smallint, v_effective_created_ats[v_index]
        ) returning id into v_contribution_id;

        insert into public.points_ledger (
          user_id, delta, status, source_type, source_id
        ) values (
          v_effective_user_ids[v_index], 5, 'awarded', 'clothing_contribution', v_contribution_id
        );
      end loop;

      if v_effective_count > 0 then
        perform public.add_clothes_to_submitter_wardrobes(v_effective_user_ids, v_clothes_id);
      end if;

      update public.pending_clothes
      set status = 'approved'
      where id = any(v_matching_pending_ids) and status = 'pending';

      insert into public.unified_review_actions (
        target_type, target_key, target_title, action, actor_user_id, actor_role,
        admin_term_id, reason, before_snapshot, after_snapshot
      ) values (
        'clothes_complete', p_target_key, v_target_title, 'approve', p_actor_user_id, p_actor_role,
        p_admin_term_id, coalesce(nullif(pg_catalog.btrim(coalesce(p_reason, '')), ''), '补全正式库空字段通过'),
        pg_catalog.jsonb_build_object('clothes', v_before_clothes, 'pending_ids', v_matching_pending_ids),
        pg_catalog.jsonb_build_object('clothes', v_after_clothes, 'clothes_id', v_clothes_id, 'pending_ids', v_matching_pending_ids)
      ) returning id into v_action_id;
    end if;

  elsif p_target_type = 'suit_new' then
    v_suit_name := pg_catalog.replace(p_target_key, 'suit:', '');
    v_target_title := v_suit_name;

    select coalesce(pg_catalog.array_agg(ps.id order by ps.created_at, ps.id), '{}'::uuid[])
      into v_matching_suit_ids
    from public.pending_suits as ps
    where ps.name = v_suit_name and ps.status = 'pending';

    if pg_catalog.cardinality(v_matching_suit_ids) = 0 then
      raise exception using errcode = 'P0002', message = '该待审核套装已处理或不存在';
    end if;

    with earliest_per_user as (
      select distinct on (ps.submitted_by)
        ps.submitted_by as user_id,
        ps.id as pending_id,
        ps.created_at
      from public.pending_suits as ps
      where ps.id = any(v_matching_suit_ids)
        and ps.submitted_by is not null
      order by ps.submitted_by, ps.created_at, ps.id
    ),
    top5 as (
      select user_id, pending_id
      from earliest_per_user
      order by created_at, pending_id, user_id
      limit 5
    )
    select
      coalesce(pg_catalog.array_agg(user_id), '{}'::uuid[]),
      coalesce(pg_catalog.array_agg(pending_id), '{}'::uuid[])
      into v_effective_user_ids, v_effective_suit_ids
    from top5;

    v_effective_count := pg_catalog.cardinality(v_effective_user_ids);

    select suit.id into v_suit_id
    from public.suits as suit
    where suit.name = v_suit_name and suit.reverted_at is null
    limit 1;

    if not found then
      insert into public.suits (name)
      values (v_suit_name)
      returning id into v_suit_id;
    end if;

    update public.pending_suits
    set status = 'approved'
    where id = any(v_matching_suit_ids) and status = 'pending';

    for v_index in 1..v_effective_count loop
      insert into public.points_ledger (
        user_id, delta, status, source_type, pending_suit_id
      ) values (
        v_effective_user_ids[v_index], 10, 'awarded', 'suit_contribution', v_effective_suit_ids[v_index]
      )
      on conflict (pending_suit_id) where pending_suit_id is not null do nothing;
    end loop;

    insert into public.unified_review_actions (
      target_type, target_key, target_title, action, actor_user_id, actor_role,
      admin_term_id, reason, before_snapshot, after_snapshot
    ) values (
      'suit_new', p_target_key, v_target_title, 'approve', p_actor_user_id, p_actor_role,
      p_admin_term_id, coalesce(nullif(pg_catalog.btrim(coalesce(p_reason, '')), ''), '套装审核通过入库'),
      pg_catalog.jsonb_build_object('pending_suit_ids', v_matching_suit_ids),
      pg_catalog.jsonb_build_object('suit_id', v_suit_id, 'name', v_suit_name, 'pending_suit_ids', v_matching_suit_ids)
    ) returning id into v_action_id;

  elsif p_target_type = 'correction' then
    v_req_id := pg_catalog.replace(p_target_key, 'correction:', '')::uuid;

    select r.* into v_req
    from public.correction_requests as r
    where r.id = v_req_id and r.status = 'pending'
    for update;

    if not found then
      raise exception using errcode = 'P0002', message = '该报错单已处理或不存在';
    end if;

    select c.* into v_existing_clothes
    from public.clothes as c
    where c.id = v_req.clothes_id and c.reverted_at is null
    for update;

    if not found then
      raise exception using errcode = 'P0002', message = '对应正式服装不存在或已被撤销';
    end if;

    v_target_title := coalesce(v_existing_clothes.name, '服装') || '（' || v_req.field_key || '）';
    v_before_clothes := pg_catalog.to_jsonb(v_existing_clothes);
    v_proposed_val := v_req.proposed_patch->v_req.field_key;

    v_new_name := v_existing_clothes.name;
    v_new_category := v_existing_clothes.category;
    v_new_game_id := v_existing_clothes.game_id;
    v_new_stars := v_existing_clothes.stars;
    v_new_scores := v_existing_clothes.scores;
    v_new_tags := v_existing_clothes.tags;
    v_new_suit_id := v_existing_clothes.suit_id;
    v_new_temp_suit := v_existing_clothes.temp_suit_name;

    if v_req.field_key = 'name' then
      v_new_name := pg_catalog.btrim(v_proposed_val #>> '{}');
      v_accepted_val := pg_catalog.to_jsonb(v_new_name);
    elsif v_req.field_key = 'category' then
      v_new_category := pg_catalog.btrim(v_proposed_val #>> '{}');
      v_accepted_val := pg_catalog.to_jsonb(v_new_category);
    elsif v_req.field_key = 'game_id' then
      v_new_game_id := pg_catalog.btrim(v_proposed_val #>> '{}');
      if v_new_game_id !~ '^[0-9]+$' then
        raise exception '短编号只允许数字';
      end if;
      v_accepted_val := pg_catalog.to_jsonb(v_new_game_id);
    elsif v_req.field_key = 'stars' then
      v_new_stars := pg_catalog.btrim(v_proposed_val #>> '{}');
      v_accepted_val := pg_catalog.to_jsonb(v_new_stars::integer);
    elsif v_req.field_key = 'tags' then
      v_new_tags := nullif(pg_catalog.btrim(v_proposed_val #>> '{}'), '');
      v_accepted_val := coalesce(pg_catalog.to_jsonb(v_new_tags), 'null'::jsonb);
    elsif v_req.field_key = 'scores' then
      v_new_scores := v_proposed_val;
      v_accepted_val := v_new_scores;
    elsif v_req.field_key = 'suit' then
      if pg_catalog.jsonb_typeof(v_proposed_val) = 'object' then
        v_new_suit_id := case when v_proposed_val->'suit_id' = 'null'::jsonb or v_proposed_val->>'suit_id' is null
          then null else (v_proposed_val->>'suit_id')::uuid end;
        v_new_temp_suit := null;
        v_accepted_val := pg_catalog.jsonb_build_object(
          'suit_id', coalesce(pg_catalog.to_jsonb(v_new_suit_id), 'null'::jsonb),
          'temp_suit_name', 'null'::jsonb,
          'needs_suit_review', false
        );
      else
        select s.id into v_new_suit_id
        from public.suits as s
        where s.name = pg_catalog.btrim(v_proposed_val #>> '{}') and s.reverted_at is null
        limit 1;
        if found then
          v_new_temp_suit := null;
        else
          v_new_suit_id := null;
          v_new_temp_suit := nullif(pg_catalog.btrim(v_proposed_val #>> '{}'), '');
        end if;
        v_accepted_val := pg_catalog.jsonb_build_object(
          'suit_id', coalesce(pg_catalog.to_jsonb(v_new_suit_id), 'null'::jsonb),
          'temp_suit_name', coalesce(pg_catalog.to_jsonb(v_new_temp_suit), 'null'::jsonb),
          'needs_suit_review', false
        );
      end if;
    else
      raise exception '不支持自动应用该字段类型：%', v_req.field_key;
    end if;

    update public.clothes as c
    set
      name = v_new_name,
      category = v_new_category,
      game_id = v_new_game_id,
      stars = v_new_stars,
      scores = v_new_scores,
      tags = v_new_tags,
      suit_id = v_new_suit_id,
      temp_suit_name = v_new_temp_suit
    where c.id = v_existing_clothes.id
    returning pg_catalog.to_jsonb(c) into v_after_clothes;

    update public.correction_requests
    set
      status = 'approved',
      accepted_patch = pg_catalog.jsonb_build_object(v_req.field_key, v_accepted_val),
      reviewed_by = case when p_actor_role = 'auto' then null else p_actor_user_id end,
      reviewed_at = pg_catalog.now(),
      resolution_note = coalesce(
        nullif(pg_catalog.btrim(coalesce(p_reason, '')), ''),
        case when p_actor_role = 'auto' then '社区 3 人核对一致自动更新正式图鉴' else '管理员审核通过并更新正式图鉴' end
      ),
      updated_at = pg_catalog.now()
    where id = v_req.id;

    if v_req.reported_by is not null then
      insert into public.points_ledger (
        user_id, delta, status, source_type, correction_request_id
      ) values (
        v_req.reported_by, 5, 'awarded', 'correction_request', v_req.id
      )
      on conflict (correction_request_id) where correction_request_id is not null do nothing;

      v_effective_user_ids := array[v_req.reported_by];
    end if;

    insert into public.unified_review_actions (
      target_type, target_key, target_title, action, actor_user_id, actor_role,
      admin_term_id, reason, before_snapshot, after_snapshot
    ) values (
      'correction', p_target_key, v_target_title, 'approve', p_actor_user_id, p_actor_role,
      p_admin_term_id, coalesce(nullif(pg_catalog.btrim(coalesce(p_reason, '')), ''), '纠错通过并更新图鉴'),
      pg_catalog.jsonb_build_object('clothes', v_before_clothes, 'correction_request_id', v_req.id),
      pg_catalog.jsonb_build_object('clothes', v_after_clothes, 'correction_request_id', v_req.id)
    ) returning id into v_action_id;

  else
    raise exception using errcode = '22023', message = '不支持的审核类型';
  end if;

  -- 为所有对该单点过“核对无误”的普通用户结算 +2 分（防重复且排除已拿提交分者）
  insert into public.points_ledger (
    user_id, delta, status, source_type, review_check_id
  )
  select chk.user_id, 2, 'awarded', 'review_check', chk.id
  from public.unified_review_checks as chk
  where chk.target_type = p_target_type
    and chk.target_key = p_target_key
    and chk.verdict = 'confirm'
    and not (chk.user_id = any(v_effective_user_ids))
  on conflict (review_check_id) where review_check_id is not null do nothing;

  -- 管理员审核通过当场结算 +2 分
  if p_actor_role in ('admin', 'super_admin') and p_actor_user_id is not null then
    insert into public.points_ledger (
      user_id, delta, status, source_type, review_action_id
    ) values (
      p_actor_user_id, 2, 'awarded', 'admin_review', v_action_id
    )
    on conflict (review_action_id) where review_action_id is not null do nothing;
  end if;

  return pg_catalog.jsonb_build_object(
    'status', 'approved',
    'action_id', v_action_id,
    'target_type', p_target_type,
    'target_key', p_target_key,
    'clothes_id', v_clothes_id,
    'suit_id', v_suit_id
  );
end;
$$;

create or replace function private_db2.p2_execute_rejection(
  p_target_type text,
  p_target_key text,
  p_actor_user_id uuid,
  p_actor_role text,
  p_admin_term_id uuid,
  p_reason text,
  p_action_name text default 'reject'
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_rep_pending_id bigint;
  v_rep public.pending_clothes%rowtype;
  v_matching_pending_ids bigint[] := '{}';
  v_suit_name text;
  v_matching_suit_ids uuid[] := '{}';
  v_req_id uuid;
  v_req public.correction_requests%rowtype;
  v_target_title text;
  v_action_id uuid;
  v_reason text := coalesce(nullif(pg_catalog.btrim(coalesce(p_reason, '')), ''), '未通过核对退回');
begin
  if p_target_type in ('clothes_new', 'clothes_complete') then
    v_rep_pending_id := pg_catalog.replace(p_target_key, 'clothes_pending:', '')::bigint;

    select p.* into v_rep
    from public.pending_clothes as p
    where p.id = v_rep_pending_id and p.status = 'pending'
    for update;

    if not found then
      raise exception using errcode = 'P0002', message = '该待审核服装已处理或不存在';
    end if;

    v_target_title := coalesce(v_rep.name, '未命名服装');

    select coalesce(pg_catalog.array_agg(p.id order by p.id), '{}'::bigint[])
      into v_matching_pending_ids
    from public.pending_clothes as p
    where p.status = 'pending'
      and p.needs_suit_review = v_rep.needs_suit_review
      and p.name is not distinct from v_rep.name
      and p.category is not distinct from v_rep.category
      and pg_catalog.btrim(coalesce(p.game_id, '')) = pg_catalog.btrim(coalesce(v_rep.game_id, ''))
      and p.stars is not distinct from v_rep.stars
      and p.scores is not distinct from v_rep.scores
      and p.suit_id is not distinct from v_rep.suit_id
      and nullif(pg_catalog.btrim(coalesce(p.temp_suit_name, '')), '')
        is not distinct from nullif(pg_catalog.btrim(coalesce(v_rep.temp_suit_name, '')), '')
      and nullif(pg_catalog.btrim(coalesce(p.tags, '')), '')
        is not distinct from nullif(pg_catalog.btrim(coalesce(v_rep.tags, '')), '');

    update public.pending_clothes
    set status = 'rejected'
    where id = any(v_matching_pending_ids) and status = 'pending';

    insert into public.unified_review_actions (
      target_type, target_key, target_title, action, actor_user_id, actor_role,
      admin_term_id, reason, before_snapshot, after_snapshot
    ) values (
      p_target_type, p_target_key, v_target_title, p_action_name, p_actor_user_id, p_actor_role,
      p_admin_term_id, v_reason,
      pg_catalog.jsonb_build_object('pending_ids', v_matching_pending_ids, 'previous_status', 'pending'),
      pg_catalog.jsonb_build_object('pending_ids', v_matching_pending_ids, 'status', 'rejected')
    ) returning id into v_action_id;

  elsif p_target_type = 'suit_new' then
    v_suit_name := pg_catalog.replace(p_target_key, 'suit:', '');
    v_target_title := v_suit_name;

    select coalesce(pg_catalog.array_agg(ps.id order by ps.created_at, ps.id), '{}'::uuid[])
      into v_matching_suit_ids
    from public.pending_suits as ps
    where ps.name = v_suit_name and ps.status = 'pending';

    if pg_catalog.cardinality(v_matching_suit_ids) = 0 then
      raise exception using errcode = 'P0002', message = '该待审核套装已处理或不存在';
    end if;

    update public.pending_suits
    set status = 'rejected'
    where id = any(v_matching_suit_ids) and status = 'pending';

    insert into public.unified_review_actions (
      target_type, target_key, target_title, action, actor_user_id, actor_role,
      admin_term_id, reason, before_snapshot, after_snapshot
    ) values (
      'suit_new', p_target_key, v_target_title, p_action_name, p_actor_user_id, p_actor_role,
      p_admin_term_id, v_reason,
      pg_catalog.jsonb_build_object('pending_suit_ids', v_matching_suit_ids, 'previous_status', 'pending'),
      pg_catalog.jsonb_build_object('pending_suit_ids', v_matching_suit_ids, 'status', 'rejected')
    ) returning id into v_action_id;

  elsif p_target_type = 'correction' then
    v_req_id := pg_catalog.replace(p_target_key, 'correction:', '')::uuid;

    select r.* into v_req
    from public.correction_requests as r
    where r.id = v_req_id and r.status = 'pending'
    for update;

    if not found then
      raise exception using errcode = 'P0002', message = '该报错单已处理或不存在';
    end if;

    v_target_title := coalesce(v_req.clothes_snapshot->>'name', '服装') || '（' || v_req.field_key || '）';

    update public.correction_requests
    set
      status = 'rejected',
      reviewed_by = case when p_actor_role = 'auto' then null else p_actor_user_id end,
      reviewed_at = pg_catalog.now(),
      resolution_note = v_reason,
      updated_at = pg_catalog.now()
    where id = v_req.id;

    insert into public.unified_review_actions (
      target_type, target_key, target_title, action, actor_user_id, actor_role,
      admin_term_id, reason, before_snapshot, after_snapshot
    ) values (
      'correction', p_target_key, v_target_title, p_action_name, p_actor_user_id, p_actor_role,
      p_admin_term_id, v_reason,
      pg_catalog.jsonb_build_object('correction_request_id', v_req.id, 'previous_status', 'pending'),
      pg_catalog.jsonb_build_object('correction_request_id', v_req.id, 'status', 'rejected')
    ) returning id into v_action_id;

  else
    raise exception using errcode = '22023', message = '不支持的审核类型';
  end if;

  -- 管理员执行普通退回当场结算 +2 分
  if p_action_name = 'reject' and p_actor_role in ('admin', 'super_admin') and p_actor_user_id is not null then
    insert into public.points_ledger (
      user_id, delta, status, source_type, review_action_id
    ) values (
      p_actor_user_id, 2, 'awarded', 'admin_review', v_action_id
    )
    on conflict (review_action_id) where review_action_id is not null do nothing;
  end if;

  return pg_catalog.jsonb_build_object(
    'status', case when p_action_name = 'permanent_block' then 'permanent_blocked' else 'rejected' end,
    'action_id', v_action_id,
    'target_type', p_target_type,
    'target_key', p_target_key
  );
end;
$$;

revoke all on function private_db2.p2_execute_approval(text, text, uuid, text, uuid, text)
  from public, anon, authenticated, service_role;
revoke all on function private_db2.p2_execute_rejection(text, text, uuid, text, uuid, text, text)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- 8. 面向前端的 6 组极简统一审核与双牵制公开 RPC
-- ---------------------------------------------------------------------

-- 8.1 统一待核对大厅队列读 RPC（排除本人提交项，支持 all / new / fix 筛选）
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
      pg_catalog.bool_or(p.submitted_by = v_user_id) as is_own,
      pg_catalog.min(p.created_at) as created_at
    from public.pending_clothes as p
    where p.status = 'pending'
    group by
      p.name, p.category, pg_catalog.btrim(coalesce(p.game_id, '')),
      p.stars, p.scores, p.suit_id,
      nullif(pg_catalog.btrim(coalesce(p.temp_suit_name, '')), ''),
      nullif(pg_catalog.btrim(coalesce(p.tags, '')), ''),
      p.needs_suit_review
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
      select c.id, c.stars, c.suit_id, c.tags
      from public.clothes as c
      where c.reverted_at is null
        and (
          (c.category is not distinct from g.category and pg_catalog.btrim(coalesce(c.game_id, '')) = g.game_id)
          or (c.name is not distinct from g.name and c.category is not distinct from g.category)
        )
      order by c.id
      limit 1
    ) as existing on true
    where not g.is_own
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
    having not pg_catalog.bool_or(ps.submitted_by = v_user_id)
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
      coalesce((
        select pg_catalog.count(*)::integer
        from public.unified_review_checks as chk
        where chk.target_type = f.target_type
          and chk.target_key = f.target_key
          and chk.verdict = 'confirm'
      ), 0) as check_confirm_count,
      coalesce((
        select pg_catalog.count(*)::integer
        from public.unified_review_checks as chk
        where chk.target_type = f.target_type
          and chk.target_key = f.target_key
          and chk.verdict = 'flag'
      ), 0) as flag_count,
      (
        select chk.verdict
        from public.unified_review_checks as chk
        where chk.target_type = f.target_type
          and chk.target_key = f.target_key
          and chk.user_id = v_user_id
        limit 1
      ) as my_verdict,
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

-- 8.2 普通用户核对 RPC（confirm=核对无误，flag=有问题；一人一票、防自审、3人自动生效/退回）
create or replace function public.cast_review_check(
  p_target_type text,
  p_target_key text,
  p_verdict text,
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
  v_verdict text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_verdict, '')));
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_existing public.unified_review_checks%rowtype;
  v_submitter_count integer := 0;
  v_is_own boolean := false;
  v_confirm_checks integer := 0;
  v_flag_checks integer := 0;
  v_rep_pending_id bigint;
  v_rep public.pending_clothes%rowtype;
  v_suit_name text;
  v_req_id uuid;
  v_req public.correction_requests%rowtype;
  v_exec_res jsonb;
begin
  if v_user_id is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '请先登录后再参与核对';
  end if;

  if p_target_type not in ('clothes_new', 'clothes_complete', 'suit_new', 'correction') then
    raise exception using errcode = '22023', message = '无效的审核类型';
  end if;

  if v_verdict not in ('confirm', 'flag') then
    raise exception using errcode = '22023', message = '核对结论只能是 confirm 或 flag';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('p2:review:' || p_target_type || ':' || p_target_key, 0)
  );

  -- 核验目标仍处于待处理状态，并统计一致提交人数与自审检查
  if p_target_type in ('clothes_new', 'clothes_complete') then
    v_rep_pending_id := pg_catalog.replace(p_target_key, 'clothes_pending:', '')::bigint;
    select p.* into v_rep from public.pending_clothes as p
    where p.id = v_rep_pending_id and p.status = 'pending' for update;
    if not found then
      raise exception using errcode = 'P0002', message = '该待核对内容已处理完成';
    end if;

    select
      pg_catalog.count(distinct p.submitted_by)::integer,
      coalesce(pg_catalog.bool_or(p.submitted_by = v_user_id), false)
      into v_submitter_count, v_is_own
    from public.pending_clothes as p
    where p.status = 'pending'
      and p.needs_suit_review = v_rep.needs_suit_review
      and p.name is not distinct from v_rep.name
      and p.category is not distinct from v_rep.category
      and pg_catalog.btrim(coalesce(p.game_id, '')) = pg_catalog.btrim(coalesce(v_rep.game_id, ''))
      and p.stars is not distinct from v_rep.stars
      and p.scores is not distinct from v_rep.scores
      and p.suit_id is not distinct from v_rep.suit_id
      and nullif(pg_catalog.btrim(coalesce(p.temp_suit_name, '')), '')
        is not distinct from nullif(pg_catalog.btrim(coalesce(v_rep.temp_suit_name, '')), '')
      and nullif(pg_catalog.btrim(coalesce(p.tags, '')), '')
        is not distinct from nullif(pg_catalog.btrim(coalesce(v_rep.tags, '')), '');

  elsif p_target_type = 'suit_new' then
    v_suit_name := pg_catalog.replace(p_target_key, 'suit:', '');
    select
      pg_catalog.count(distinct ps.submitted_by)::integer,
      coalesce(pg_catalog.bool_or(ps.submitted_by = v_user_id), false)
      into v_submitter_count, v_is_own
    from public.pending_suits as ps
    where ps.name = v_suit_name and ps.status = 'pending';

    if v_submitter_count = 0 then
      raise exception using errcode = 'P0002', message = '该套装申请已处理完成';
    end if;

  elsif p_target_type = 'correction' then
    v_req_id := pg_catalog.replace(p_target_key, 'correction:', '')::uuid;
    select r.* into v_req from public.correction_requests as r
    where r.id = v_req_id and r.status = 'pending' for update;
    if not found then
      raise exception using errcode = 'P0002', message = '该报错单已处理完成';
    end if;
    v_submitter_count := 1;
    v_is_own := (v_req.reported_by = v_user_id);
  end if;

  if v_is_own then
    raise exception using errcode = '42501', message = '不能核对自己提交的内容';
  end if;

  -- 一人一票与幂等检查
  select chk.* into v_existing
  from public.unified_review_checks as chk
  where chk.target_type = p_target_type
    and chk.target_key = p_target_key
    and chk.user_id = v_user_id;

  if found then
    if v_existing.verdict = v_verdict then
      return pg_catalog.jsonb_build_object(
        'status', 'pending',
        'verdict', v_verdict,
        'idempotent', true
      );
    end if;
    raise exception using errcode = '42501', message = '每条待核对内容每人限操作一次，提交后不可修改';
  end if;

  insert into public.unified_review_checks (
    target_type, target_key, user_id, verdict, reason
  ) values (
    p_target_type, p_target_key, v_user_id, v_verdict, v_reason
  );

  select
    pg_catalog.count(*) filter (where chk.verdict = 'confirm')::integer,
    pg_catalog.count(*) filter (where chk.verdict = 'flag')::integer
    into v_confirm_checks, v_flag_checks
  from public.unified_review_checks as chk
  where chk.target_type = p_target_type
    and chk.target_key = p_target_key;

  if v_verdict = 'confirm' and (v_submitter_count + v_confirm_checks) >= 3 then
    v_exec_res := private_db2.p2_execute_approval(
      p_target_type, p_target_key, v_user_id, 'auto', null::uuid,
      '社区 3 人核对一致自动生效'
    );
    return v_exec_res || pg_catalog.jsonb_build_object(
      'auto_resolved', true,
      'confirm_count', v_submitter_count + v_confirm_checks
    );
  end if;

  if v_verdict = 'flag' and v_flag_checks >= 3 then
    v_exec_res := private_db2.p2_execute_rejection(
      p_target_type, p_target_key, v_user_id, 'auto', null::uuid,
      coalesce(v_reason, '累计 3 位用户标记存在问题自动退回重改'),
      'reject'
    );
    return v_exec_res || pg_catalog.jsonb_build_object(
      'auto_resolved', true,
      'flag_count', v_flag_checks
    );
  end if;

  return pg_catalog.jsonb_build_object(
    'status', 'pending',
    'verdict', v_verdict,
    'confirm_count', v_submitter_count + v_confirm_checks,
    'flag_count', v_flag_checks,
    'auto_resolved', false,
    'idempotent', false
  );
end;
$$;

-- 8.3 管理员单人快速审核 RPC（通过 / 退回；禁止自审；当场结算 +2）
create or replace function public.admin_review_action(
  p_target_type text,
  p_target_key text,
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
  v_actor uuid := (select auth.uid());
  v_super boolean := public.is_super_admin();
  v_term public.admin_terms%rowtype;
  v_action text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_action, '')));
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_is_own boolean := false;
  v_rep_pending_id bigint;
  v_rep public.pending_clothes%rowtype;
  v_suit_name text;
  v_req_id uuid;
  v_req public.correction_requests%rowtype;
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '请先登录';
  end if;

  if not v_super then
    select * into v_term from private_db2.current_admin_term(v_actor, pg_catalog.now());
    if v_term.id is null then
      raise exception using errcode = '42501', message = '仅当前有效管理员或站长可执行审核';
    end if;
  end if;

  if p_target_type not in ('clothes_new', 'clothes_complete', 'suit_new', 'correction') then
    raise exception using errcode = '22023', message = '无效的审核类型';
  end if;

  if v_action not in ('approve', 'reject') then
    raise exception using errcode = '22023', message = '操作必须是 approve 或 reject';
  end if;

  if v_action = 'reject' and v_reason is null then
    raise exception using errcode = '22023', message = '退回必须填写简短原因';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('p2:review:' || p_target_type || ':' || p_target_key, 0)
  );

  -- 防自审检查
  if p_target_type in ('clothes_new', 'clothes_complete') then
    v_rep_pending_id := pg_catalog.replace(p_target_key, 'clothes_pending:', '')::bigint;
    select p.* into v_rep from public.pending_clothes as p
    where p.id = v_rep_pending_id and p.status = 'pending';
    if not found then
      raise exception using errcode = 'P0002', message = '该待审核服装已处理或不存在';
    end if;
    select coalesce(pg_catalog.bool_or(p.submitted_by = v_actor), false) into v_is_own
    from public.pending_clothes as p
    where p.status = 'pending'
      and p.needs_suit_review = v_rep.needs_suit_review
      and p.name is not distinct from v_rep.name
      and p.category is not distinct from v_rep.category
      and pg_catalog.btrim(coalesce(p.game_id, '')) = pg_catalog.btrim(coalesce(v_rep.game_id, ''))
      and p.stars is not distinct from v_rep.stars
      and p.scores is not distinct from v_rep.scores
      and p.suit_id is not distinct from v_rep.suit_id
      and nullif(pg_catalog.btrim(coalesce(p.temp_suit_name, '')), '')
        is not distinct from nullif(pg_catalog.btrim(coalesce(v_rep.temp_suit_name, '')), '')
      and nullif(pg_catalog.btrim(coalesce(p.tags, '')), '')
        is not distinct from nullif(pg_catalog.btrim(coalesce(v_rep.tags, '')), '');
  elsif p_target_type = 'suit_new' then
    v_suit_name := pg_catalog.replace(p_target_key, 'suit:', '');
    select coalesce(pg_catalog.bool_or(ps.submitted_by = v_actor), false) into v_is_own
    from public.pending_suits as ps
    where ps.name = v_suit_name and ps.status = 'pending';
  elsif p_target_type = 'correction' then
    v_req_id := pg_catalog.replace(p_target_key, 'correction:', '')::uuid;
    select r.* into v_req from public.correction_requests as r
    where r.id = v_req_id and r.status = 'pending';
    if not found then
      raise exception using errcode = 'P0002', message = '该报错单已处理或不存在';
    end if;
    v_is_own := (v_req.reported_by = v_actor);
  end if;

  if v_is_own then
    raise exception using errcode = '42501', message = '管理员不能审核自己提交的数据';
  end if;

  if v_action = 'approve' then
    return private_db2.p2_execute_approval(
      p_target_type, p_target_key, v_actor,
      case when v_super then 'super_admin' else 'admin' end,
      v_term.id, v_reason
    );
  else
    return private_db2.p2_execute_rejection(
      p_target_type, p_target_key, v_actor,
      case when v_super then 'super_admin' else 'admin' end,
      v_term.id, v_reason, 'reject'
    );
  end if;
end;
$$;

-- 8.4 高危双签：永久删除 / 拉黑（普通管理员 2 人确认，站长 1 人直接生效）
create or replace function public.admin_permanent_block(
  p_target_type text,
  p_target_key text,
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
  v_term public.admin_terms%rowtype;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_blk public.unified_permanent_blocks%rowtype;
  v_sig_count integer := 0;
  v_target_title text := p_target_key;
  v_block_key text := p_target_key;
  v_rep_pending_id bigint;
  v_rep public.pending_clothes%rowtype;
  v_req_id uuid;
  v_req public.correction_requests%rowtype;
  v_is_own boolean := false;
  v_exec_res jsonb;
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '请先登录';
  end if;

  if not v_super then
    select * into v_term from private_db2.current_admin_term(v_actor, pg_catalog.now());
    if v_term.id is null then
      raise exception using errcode = '42501', message = '仅当前有效管理员或站长可发起永久拉黑';
    end if;
  end if;

  if p_target_type not in ('clothes_new', 'clothes_complete', 'suit_new', 'correction') then
    raise exception using errcode = '22023', message = '无效的审核类型';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('p2:review:' || p_target_type || ':' || p_target_key, 0)
  );

  -- 解析标题、防重提键和自审检查
  if p_target_type in ('clothes_new', 'clothes_complete') then
    v_rep_pending_id := pg_catalog.replace(p_target_key, 'clothes_pending:', '')::bigint;
    select p.* into v_rep from public.pending_clothes as p
    where p.id = v_rep_pending_id and p.status = 'pending';
    if not found then
      raise exception using errcode = 'P0002', message = '该待审核服装已处理或不存在';
    end if;
    v_target_title := coalesce(v_rep.name, '未命名服装');
    v_block_key := 'clothes_key:' || pg_catalog.btrim(v_rep.category) || ':' || pg_catalog.btrim(v_rep.game_id) || ':' || pg_catalog.btrim(v_rep.name);
    v_is_own := (v_rep.submitted_by = v_actor);
  elsif p_target_type = 'suit_new' then
    v_target_title := pg_catalog.replace(p_target_key, 'suit:', '');
    v_block_key := p_target_key;
    select coalesce(pg_catalog.bool_or(ps.submitted_by = v_actor), false) into v_is_own
    from public.pending_suits as ps where ps.name = v_target_title and ps.status = 'pending';
  elsif p_target_type = 'correction' then
    v_req_id := pg_catalog.replace(p_target_key, 'correction:', '')::uuid;
    select r.* into v_req from public.correction_requests as r
    where r.id = v_req_id and r.status = 'pending';
    if not found then
      raise exception using errcode = 'P0002', message = '该报错单已处理或不存在';
    end if;
    v_target_title := coalesce(v_req.clothes_snapshot->>'name', '服装') || '（' || v_req.field_key || '）';
    v_block_key := 'correction_field:' || v_req.clothes_id || ':' || v_req.field_key || ':' || pg_catalog.md5(v_req.proposed_patch::text);
    v_is_own := (v_req.reported_by = v_actor);
  end if;

  if v_is_own then
    raise exception using errcode = '42501', message = '不能对自己提交的数据发起永久拉黑';
  end if;

  select blk.* into v_blk
  from public.unified_permanent_blocks as blk
  where blk.target_type = p_target_type
    and blk.target_key = p_target_key
    and blk.status = 'pending_cosign'
  for update;

  if not found then
    if v_reason is null then
      raise exception using errcode = '22023', message = '首位发起永久拉黑的管理员必须填写原因';
    end if;

    insert into public.unified_permanent_blocks (
      target_type, target_key, target_title, reason, status, proposed_by
    ) values (
      p_target_type, p_target_key, v_target_title, v_reason, 'pending_cosign', v_actor
    ) returning * into v_blk;
  else
    v_reason := coalesce(v_reason, v_blk.reason);
  end if;

  insert into public.unified_permanent_block_signatures (
    block_id, signer_user_id, admin_term_id, signature_source
  ) values (
    v_blk.id, v_actor, v_term.id, case when v_super then 'super_admin' else 'admin' end
  )
  on conflict (block_id, signer_user_id) do nothing;

  select pg_catalog.count(*)::integer into v_sig_count
  from public.unified_permanent_block_signatures as sig
  left join public.admin_terms as term on term.id = sig.admin_term_id
  where sig.block_id = v_blk.id
    and (
      sig.signature_source = 'super_admin'
      or (term.status = 'active' and term.starts_at <= pg_catalog.now() and term.scheduled_end_at > pg_catalog.now())
    );

  if not v_super and v_sig_count < 2 then
    return pg_catalog.jsonb_build_object(
      'status', 'awaiting_cosign',
      'block_id', v_blk.id,
      'reason', v_blk.reason,
      'signature_count', v_sig_count,
      'required_signatures', 2
    );
  end if;

  -- 执行永久拉黑：写入防重提阻断键并关闭目标待审记录
  update public.unified_permanent_blocks
  set status = 'executed',
      executed_by = v_actor,
      executed_at = pg_catalog.now(),
      target_key = v_block_key
  where id = v_blk.id;

  v_exec_res := private_db2.p2_execute_rejection(
    p_target_type, p_target_key, v_actor,
    case when v_super then 'super_admin' else 'admin' end,
    v_term.id, '永久拉黑：' || v_blk.reason, 'permanent_block'
  );

  return v_exec_res || pg_catalog.jsonb_build_object(
    'block_id', v_blk.id,
    'signature_count', v_sig_count
  );
end;
$$;

-- 8.5 管事牵制：透明审核日志 + 其他管理员一键撤销/还原错误决定
create or replace function public.list_recent_admin_decisions(
  p_limit integer default 30
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_super boolean := public.is_super_admin();
  v_limit integer := least(greatest(coalesce(p_limit, 30), 1), 100);
  v_rows jsonb := '[]'::jsonb;
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true'
    or (not v_super and not private_db2.is_effective_ordinary_admin(v_actor, pg_catalog.now())) then
    raise exception using errcode = '42501', message = '仅当前有效管理员或站长可查看审核记录';
  end if;

  select coalesce(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'action_id', row_data.id,
        'target_type', row_data.target_type,
        'target_key', row_data.target_key,
        'target_title', row_data.target_title,
        'action', row_data.action,
        'actor_role', row_data.actor_role,
        'actor_name', row_data.actor_name,
        'is_mine', row_data.actor_user_id = v_actor,
        'reason', row_data.reason,
        'reverted_by_action_id', row_data.reverted_by_action_id,
        'reverts_action_id', row_data.reverts_action_id,
        'can_revert', (
          row_data.action in ('approve', 'reject')
          and row_data.reverted_by_action_id is null
          and (v_super or row_data.actor_user_id is distinct from v_actor)
        ),
        'created_at', row_data.created_at
      )
      order by row_data.created_at desc, row_data.id desc
    ),
    '[]'::jsonb
  ) into v_rows
  from (
    select
      a.*,
      case
        when a.actor_role = 'auto' then '社区自动'
        when a.actor_user_id is null then '已注销用户'
        when nullif(pg_catalog.btrim(p.username), '') is not null then pg_catalog.btrim(p.username)
        else '管理员-' || pg_catalog.upper(pg_catalog.substr(pg_catalog.md5(a.actor_user_id::text), 1, 6))
      end as actor_name
    from public.unified_review_actions as a
    left join public.profiles as p on p.id = a.actor_user_id
    order by a.created_at desc, a.id desc
    limit v_limit
  ) as row_data;

  return v_rows;
end;
$$;

create or replace function public.revert_admin_review_decision(
  p_action_id uuid,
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
  v_term public.admin_terms%rowtype;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_orig public.unified_review_actions%rowtype;
  v_revert_id uuid;
  v_clothes_id text;
  v_suit_id uuid;
  v_req_id uuid;
  v_before_clothes jsonb;
  v_pending_ids bigint[];
  v_suit_pending_ids uuid[];
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '请先登录';
  end if;

  if not v_super then
    select * into v_term from private_db2.current_admin_term(v_actor, pg_catalog.now());
    if v_term.id is null then
      raise exception using errcode = '42501', message = '仅当前有效管理员或站长可撤销审核决定';
    end if;
  end if;

  if v_reason is null then
    raise exception using errcode = '22023', message = '撤销审核决定必须填写原因';
  end if;

  select a.* into v_orig
  from public.unified_review_actions as a
  where a.id = p_action_id
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = '目标审核记录不存在';
  end if;

  if v_orig.action not in ('approve', 'reject') then
    raise exception using errcode = '22023', message = '仅支持撤销通过或退回决定';
  end if;

  if v_orig.reverted_by_action_id is not null then
    raise exception using errcode = '40001', message = '该审核决定已被撤销，不能重复撤销';
  end if;

  if not v_super and v_orig.actor_user_id = v_actor then
    raise exception using errcode = '42501', message = '普通管理员需由其他管理员或站长复核撤销自己的决定';
  end if;

  if v_orig.action = 'reject' then
    -- 撤销错误退回：将对应待审单恢复回 pending，重新回到待核对大厅
    if v_orig.target_type in ('clothes_new', 'clothes_complete') then
      select coalesce(pg_catalog.array_agg(val::bigint), '{}'::bigint[])
        into v_pending_ids
      from pg_catalog.jsonb_array_elements_text(coalesce(v_orig.before_snapshot->'pending_ids', '[]'::jsonb)) as val;

      update public.pending_clothes
      set status = 'pending'
      where id = any(v_pending_ids) and status = 'rejected';

    elsif v_orig.target_type = 'suit_new' then
      select coalesce(pg_catalog.array_agg(val::uuid), '{}'::uuid[])
        into v_suit_pending_ids
      from pg_catalog.jsonb_array_elements_text(coalesce(v_orig.before_snapshot->'pending_suit_ids', '[]'::jsonb)) as val;

      update public.pending_suits
      set status = 'pending'
      where id = any(v_suit_pending_ids) and status = 'rejected';

    elsif v_orig.target_type = 'correction' then
      v_req_id := (v_orig.before_snapshot->>'correction_request_id')::uuid;
      update public.correction_requests
      set status = 'pending',
          reviewed_by = null,
          reviewed_at = null,
          resolution_note = null,
          accepted_patch = null,
          updated_at = pg_catalog.now()
      where id = v_req_id and status = 'rejected';
    end if;

  else
    -- 撤销错误通过：按快照恢复正式图鉴（新建记录软撤销，补全/改错按 before_snapshot 精准还原）
    if v_orig.target_type = 'clothes_new' then
      v_clothes_id := v_orig.after_snapshot->>'clothes_id';
      update public.clothes
      set reverted_at = pg_catalog.now()
      where id = v_clothes_id and reverted_at is null;

      select coalesce(pg_catalog.array_agg(val::bigint), '{}'::bigint[])
        into v_pending_ids
      from pg_catalog.jsonb_array_elements_text(coalesce(v_orig.after_snapshot->'pending_ids', '[]'::jsonb)) as val;

      update public.pending_clothes
      set status = 'rejected'
      where id = any(v_pending_ids) and status = 'approved';

    elsif v_orig.target_type = 'clothes_complete' then
      v_before_clothes := v_orig.before_snapshot->'clothes';
      v_clothes_id := v_before_clothes->>'id';
      update public.clothes
      set
        stars = v_before_clothes->>'stars',
        scores = v_before_clothes->'scores',
        suit_id = case when v_before_clothes->>'suit_id' is null then null else (v_before_clothes->>'suit_id')::uuid end,
        temp_suit_name = v_before_clothes->>'temp_suit_name',
        tags = v_before_clothes->>'tags'
      where id = v_clothes_id;

    elsif v_orig.target_type = 'suit_new' then
      v_suit_id := (v_orig.after_snapshot->>'suit_id')::uuid;
      update public.suits
      set reverted_at = pg_catalog.now()
      where id = v_suit_id and reverted_at is null;

      select coalesce(pg_catalog.array_agg(val::uuid), '{}'::uuid[])
        into v_suit_pending_ids
      from pg_catalog.jsonb_array_elements_text(coalesce(v_orig.after_snapshot->'pending_suit_ids', '[]'::jsonb)) as val;

      update public.pending_suits
      set status = 'rejected'
      where id = any(v_suit_pending_ids) and status = 'approved';

    elsif v_orig.target_type = 'correction' then
      v_before_clothes := v_orig.before_snapshot->'clothes';
      v_clothes_id := v_before_clothes->>'id';
      v_req_id := (v_orig.before_snapshot->>'correction_request_id')::uuid;

      update public.clothes
      set
        name = v_before_clothes->>'name',
        category = v_before_clothes->>'category',
        game_id = v_before_clothes->>'game_id',
        stars = v_before_clothes->>'stars',
        scores = v_before_clothes->'scores',
        suit_id = case when v_before_clothes->>'suit_id' is null then null else (v_before_clothes->>'suit_id')::uuid end,
        temp_suit_name = v_before_clothes->>'temp_suit_name',
        tags = v_before_clothes->>'tags'
      where id = v_clothes_id;

      update public.correction_requests
      set status = 'rejected',
          accepted_patch = null,
          reviewed_by = v_actor,
          reviewed_at = pg_catalog.now(),
          resolution_note = '撤销原通过决定：' || v_reason,
          updated_at = pg_catalog.now()
      where id = v_req_id and status = 'approved';
    end if;
  end if;

  insert into public.unified_review_actions (
    target_type, target_key, target_title, action, actor_user_id, actor_role,
    admin_term_id, reason, before_snapshot, after_snapshot, reverts_action_id
  ) values (
    v_orig.target_type, v_orig.target_key, v_orig.target_title, 'revert', v_actor,
    case when v_super then 'super_admin' else 'admin' end,
    v_term.id, v_reason, v_orig.after_snapshot, v_orig.before_snapshot, v_orig.id
  ) returning id into v_revert_id;

  update public.unified_review_actions
  set reverted_by_action_id = v_revert_id
  where id = v_orig.id;

  return pg_catalog.jsonb_build_object(
    'status', 'reverted',
    'revert_action_id', v_revert_id,
    'reverted_action_id', v_orig.id
  );
end;
$$;

-- 8.6 管人牵制：当前有效管理员名单 + 3 人联名罢免（站长可单人撤权兜底）
create or replace function public.list_current_admins()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_super boolean := public.is_super_admin();
  v_now timestamptz := pg_catalog.now();
  v_rows jsonb := '[]'::jsonb;
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true'
    or (not v_super and not private_db2.is_effective_ordinary_admin(v_actor, v_now)) then
    raise exception using errcode = '42501', message = '仅当前有效管理员或站长可查看当月管理员名单';
  end if;

  select coalesce(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'term_id', t.id,
        'user_id', t.user_id,
        'display_name', case
          when nullif(pg_catalog.btrim(p.username), '') is not null then pg_catalog.btrim(p.username)
          else '管理员-' || pg_catalog.upper(pg_catalog.substr(pg_catalog.md5(t.user_id::text), 1, 6))
        end,
        'source', t.source,
        'starts_at', t.starts_at,
        'scheduled_end_at', t.scheduled_end_at,
        'is_self', t.user_id = v_actor,
        'removal_vote_count', coalesce((
          select pg_catalog.count(*)::integer
          from public.admin_removal_votes as v
          join public.admin_terms as vt on vt.id = v.voter_term_id
          where v.term_id = t.id
            and vt.status = 'active'
            and vt.starts_at <= v_now
            and vt.scheduled_end_at > v_now
        ), 0),
        'required_removal_votes', 3,
        'i_voted_remove', exists (
          select 1 from public.admin_removal_votes as v
          where v.term_id = t.id and v.voter_user_id = v_actor
        )
      )
      order by coalesce(t.candidate_order, 999), t.created_at, t.id
    ),
    '[]'::jsonb
  ) into v_rows
  from public.admin_terms as t
  left join public.profiles as p on p.id = t.user_id
  where t.status = 'active'
    and t.starts_at <= v_now
    and t.scheduled_end_at > v_now;

  return v_rows;
end;
$$;

create or replace function public.vote_remove_admin(
  p_term_id uuid,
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
  v_now timestamptz := pg_catalog.now();
  v_actor_term public.admin_terms%rowtype;
  v_target_term public.admin_terms%rowtype;
  v_reason text := nullif(pg_catalog.btrim(coalesce(p_reason, '')), '');
  v_vote_count integer := 0;
begin
  if v_actor is null
    or coalesce((select auth.jwt())->>'is_anonymous', 'false') = 'true' then
    raise exception using errcode = '42501', message = '请先登录';
  end if;

  if not v_super then
    select * into v_actor_term from private_db2.current_admin_term(v_actor, v_now);
    if v_actor_term.id is null then
      raise exception using errcode = '42501', message = '仅当前有效管理员或站长可发起罢免';
    end if;
  end if;

  if v_reason is null then
    raise exception using errcode = '22023', message = '发起或确认罢免必须填写原因';
  end if;

  select t.* into v_target_term
  from public.admin_terms as t
  where t.id = p_term_id
    and t.status = 'active'
    and t.starts_at <= v_now
    and t.scheduled_end_at > v_now
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = '目标管理员任期不存在或已失效';
  end if;

  if v_target_term.user_id = v_actor then
    raise exception using errcode = '42501', message = '不能对自己发起罢免';
  end if;

  if exists (
    select 1 from public.profiles as p
    where p.id = v_target_term.user_id
      and (p.role_level = 2 or p.role = 'super_admin')
  ) then
    raise exception using errcode = '42501', message = '不能罢免站长权限';
  end if;

  if v_super then
    update public.admin_terms
    set status = 'revoked',
        ended_at = v_now,
        ended_by = v_actor,
        end_reason = '站长撤销管理员权限：' || v_reason
    where id = v_target_term.id;

    return pg_catalog.jsonb_build_object(
      'status', 'revoked',
      'term_id', v_target_term.id,
      'revoked_by', 'super_admin',
      'vote_count', 1,
      'required_votes', 1
    );
  end if;

  insert into public.admin_removal_votes (
    term_id, target_user_id, voter_user_id, voter_term_id, reason
  ) values (
    v_target_term.id, v_target_term.user_id, v_actor, v_actor_term.id, v_reason
  )
  on conflict (term_id, voter_user_id) do nothing;

  select pg_catalog.count(*)::integer into v_vote_count
  from public.admin_removal_votes as v
  join public.admin_terms as vt on vt.id = v.voter_term_id
  where v.term_id = v_target_term.id
    and vt.status = 'active'
    and vt.starts_at <= v_now
    and vt.scheduled_end_at > v_now;

  if v_vote_count >= 3 then
    update public.admin_terms
    set status = 'revoked',
        ended_at = v_now,
        ended_by = v_actor,
        end_reason = '3 位管理员联名罢免：' || v_reason
    where id = v_target_term.id;

    return pg_catalog.jsonb_build_object(
      'status', 'revoked',
      'term_id', v_target_term.id,
      'revoked_by', 'majority_admins',
      'vote_count', v_vote_count,
      'required_votes', 3
    );
  end if;

  return pg_catalog.jsonb_build_object(
    'status', 'voting',
    'term_id', v_target_term.id,
    'vote_count', v_vote_count,
    'required_votes', 3
  );
end;
$$;

-- 更新能力读取 RPC，兼容既有字段并暴露 P2 统一审核能力
create or replace function public.get_current_admin_capabilities()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := (select auth.uid());
  v_term public.admin_terms%rowtype;
  v_super boolean;
  v_is_admin boolean;
begin
  if v_user_id is null then
    raise exception using errcode = '42501', message = '请先登录';
  end if;

  v_super := public.is_super_admin();
  select * into v_term from private_db2.current_admin_term(v_user_id, pg_catalog.now());
  v_is_admin := v_super or v_term.id is not null;

  return pg_catalog.jsonb_build_object(
    'is_super_admin', v_super,
    'is_ordinary_admin', (not v_super) and v_term.id is not null,
    'can_access_admin_view', v_is_admin,
    'can_admin_review', v_is_admin,
    'can_revert_decision', v_is_admin,
    'can_vote_remove_admin', v_is_admin,
    'can_permanent_block', v_is_admin,
    'can_review_low_risk', v_is_admin,
    'can_cosign_suit', v_is_admin,
    'can_cosign_jury_reject', v_is_admin,
    'can_manage_manual_terms', v_super,
    'can_manage_feature_requests', v_super,
    'active_term', case when v_term.id is null then null else pg_catalog.jsonb_build_object(
      'id', v_term.id,
      'source', v_term.source,
      'starts_at', v_term.starts_at,
      'scheduled_end_at', v_term.scheduled_end_at
    ) end
  );
end;
$$;

-- 精确授予公开 RPC 权限
revoke all on function public.list_unified_review_queue(text) from public, anon, authenticated, service_role;
grant execute on function public.list_unified_review_queue(text) to authenticated, service_role;

revoke all on function public.cast_review_check(text, text, text, text) from public, anon, authenticated, service_role;
grant execute on function public.cast_review_check(text, text, text, text) to authenticated, service_role;

revoke all on function public.admin_review_action(text, text, text, text) from public, anon, authenticated, service_role;
grant execute on function public.admin_review_action(text, text, text, text) to authenticated, service_role;

revoke all on function public.admin_permanent_block(text, text, text) from public, anon, authenticated, service_role;
grant execute on function public.admin_permanent_block(text, text, text) to authenticated, service_role;

revoke all on function public.list_recent_admin_decisions(integer) from public, anon, authenticated, service_role;
grant execute on function public.list_recent_admin_decisions(integer) to authenticated, service_role;

revoke all on function public.revert_admin_review_decision(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.revert_admin_review_decision(uuid, text) to authenticated, service_role;

revoke all on function public.list_current_admins() from public, anon, authenticated, service_role;
grant execute on function public.list_current_admins() to authenticated, service_role;

revoke all on function public.vote_remove_admin(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.vote_remove_admin(uuid, text) to authenticated, service_role;

revoke all on function public.get_current_admin_capabilities() from public, anon, authenticated, service_role;
grant execute on function public.get_current_admin_capabilities() to authenticated, service_role;

commit;
