begin;

-- DB-22 P0 安全止血与底层稳定性事务回归测试（结束时 ROLLBACK，不留任何持久副作用）

do $$
declare
  v_user_a uuid := 'db220000-0000-4000-8000-000000000001'::uuid;
  v_user_b uuid := 'db220000-0000-4000-8000-000000000002'::uuid;
  v_super uuid := 'db220000-0000-4000-8000-000000000099'::uuid;
  v_count bigint;
  v_item_returned uuid := 'db220000-0000-4000-8000-000000000101'::uuid;
  v_cand_returned_1 uuid := 'db220000-0000-4000-8000-000000000102'::uuid;
  v_cand_returned_2 uuid := 'db220000-0000-4000-8000-000000000103'::uuid;
  v_item_rejected uuid := 'db220000-0000-4000-8000-000000000201'::uuid;
  v_cand_rejected_1 uuid := 'db220000-0000-4000-8000-000000000202'::uuid;
  v_cand_rejected_2 uuid := 'db220000-0000-4000-8000-000000000203'::uuid;
  v_errcode text;
  v_day2_run timestamptz := timestamptz '2020-05-02 00:05:00+08';
  v_target_month date := date '2020-04-01';
  v_service_month date := date '2020-05-01';
  v_rotate_res jsonb;
  v_pending_id bigint;
  v_contrib_id uuid := 'db220000-0000-4000-8000-000000000301'::uuid;
  v_event_id uuid := 'db220000-0000-4000-8000-000000000302'::uuid;
begin
  -- 1. 验证硬编码邮箱策略、旧 role='admin' 策略、全站读策略已清除
  if exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and (
        (tablename = 'profiles' and policyname = '允许已登录用户读取档案')
        or (tablename = 'clothes' and policyname in ('管理员权限', '仅管理员可操作图鉴'))
      )
  ) then
    raise exception 'DB22_ASSERT: insecure legacy RLS policy still exists';
  end if;

  -- 2. 验证核心表对 anon/authenticated 不再具备 TRUNCATE/DELETE/多余写权限
  if exists (
    select 1 from information_schema.role_table_grants
    where table_schema = 'public'
      and table_name in ('profiles', 'clothes', 'user_quotas', 'user_wardrobes')
      and grantee in ('anon', 'authenticated')
      and privilege_type in ('TRUNCATE', 'DELETE', 'TRIGGER', 'REFERENCES')
  ) then
    raise exception 'DB22_ASSERT: dangerous table privilege (TRUNCATE/DELETE/TRIGGER/REFERENCES) still granted';
  end if;

  if exists (
    select 1 from information_schema.role_table_grants
    where table_schema = 'public'
      and table_name = 'clothes'
      and grantee in ('anon', 'authenticated')
      and privilege_type in ('INSERT', 'UPDATE')
  ) then
    raise exception 'DB22_ASSERT: clothes direct write privilege still granted';
  end if;

  -- 准备测试账号
  insert into auth.users (id, email, aud, role, raw_user_meta_data, created_at, updated_at)
  values
    (v_user_a, 'db22-a@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_user_b, 'db22-b@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_super, 'db22-super@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now())
  on conflict (id) do nothing;

  insert into public.profiles (id, email, nickname, username, role, role_level)
  values
    (v_user_a, 'db22-a@example.test', '用户A', 'db22_user_a', 'user', 0),
    (v_user_b, 'db22-b@example.test', '用户B', 'db22_user_b', 'user', 0),
    (v_super, 'db22-super@example.test', '站长', 'db22_super', 'super_admin', 2)
  on conflict (id) do update set
    role = excluded.role,
    role_level = excluded.role_level;

  -- 3. 验证普通登录用户只能读取自己的 profiles，不能读他人
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_user_a::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);

  select count(*) into v_count from public.profiles;
  if v_count <> 1 then
    raise exception 'DB22_ASSERT: ordinary authenticated user saw % profiles instead of 1', v_count;
  end if;

  -- 4. 验证普通登录用户调用 4 个管理员 RPC 时在入口即被 42501 拒绝
  begin
    perform public.review_low_risk_clothes_candidate(-1, 'approved', null);
    raise exception 'DB22_ASSERT: review_low_risk_clothes_candidate allowed ordinary user';
  exception when sqlstate '42501' then null;
  end;

  begin
    perform public.review_pending_suit('DB22不存在套装', 'approve', null);
    raise exception 'DB22_ASSERT: review_pending_suit allowed ordinary user';
  exception when sqlstate '42501' then null;
  end;

  begin
    perform public.admin_reject_jury_candidate(v_cand_rejected_1, '尝试探测');
    raise exception 'DB22_ASSERT: admin_reject_jury_candidate allowed ordinary user';
  exception when sqlstate '42501' then null;
  end;

  begin
    perform public.submit_admin_governance_action('candidate_exclusion_create', v_super, null, '探测超管', now(), now() + interval '1 day');
    raise exception 'DB22_ASSERT: submit_admin_governance_action allowed ordinary user';
  exception when sqlstate '42501' then null;
  end;

  -- 切回超管确认仍可读取全量 profiles
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_super::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  select count(*) into v_count from public.profiles;
  if v_count < 3 then
    raise exception 'DB22_ASSERT: super_admin could not read all profiles (saw %)', v_count;
  end if;

  execute 'reset role';

  -- 5. 验证 DB-21 重入触发器：正常退回 (returned) 允许原参与者参与新一轮；永久驳回 (rejected) 仍阻止原参与者
  insert into public.clothes (id, name, category, game_id, stars, scores)
  values
    ('db22_cloth_returned', 'DB22正常退回测试装', '连衣裙', '999991', '5', '{"simple":100}'::jsonb),
    ('db22_cloth_rejected', 'DB22永久驳回测试装', '连衣裙', '999992', '5', '{"simple":100}'::jsonb);

  insert into public.re_review_items (id, reason, status, clothes_id, payload, submitted_by)
  values
    (v_item_returned, 'missing_suit', 'pending', 'db22_cloth_returned', '{"name":"DB22正常退回测试装"}'::jsonb, v_user_b),
    (v_item_rejected, 'missing_suit', 'pending', 'db22_cloth_rejected', '{"name":"DB22永久驳回测试装"}'::jsonb, v_user_b);

  insert into public.re_review_candidates (id, re_review_item_id, payload, submitted_by, status)
  values
    (v_cand_returned_1, v_item_returned, '{"name":"DB22正常退回测试"}'::jsonb, v_user_a, 'returned'),
    (v_cand_rejected_1, v_item_rejected, '{"name":"DB22永久驳回测试"}'::jsonb, v_user_a, 'rejected');

  -- returned 后，原提交者 v_user_a 可以再次提交与参与（不再误封）
  insert into public.re_review_candidates (id, re_review_item_id, payload, submitted_by, status)
  values (v_cand_returned_2, v_item_returned, '{"name":"DB22正常退回第二轮"}'::jsonb, v_user_a, 'voting');

  -- rejected 后，原提交者 v_user_a 提交新候选必须仍被 42501 拒绝
  begin
    insert into public.re_review_candidates (id, re_review_item_id, payload, submitted_by, status)
    values (v_cand_rejected_2, v_item_rejected, '{"name":"DB22永久驳回违规重投"}'::jsonb, v_user_a, 'voting');
    raise exception 'DB22_ASSERT: rejected reentry trigger failed to block original submitter';
  exception when sqlstate '42501' then null;
  end;

  -- 6. 验证 pg_cron 月度冻结与轮换非 1 日自动补跑（自愈）及完成后 no-op
  insert into public.pending_clothes (name, category, game_id, stars, scores, status, submitted_by)
  values ('DB22冻结测试装', '连衣裙', '999993', 5, '{"simple":100}'::jsonb, 'approved', v_user_a)
  returning id into v_pending_id;

  insert into public.clothing_contributions (
    id, event_id, clothes_id, user_id, source_pending_id, contribution_type, contribution_rank, source_created_at
  ) values (
    v_contrib_id, v_event_id, 'db22_cloth_returned', v_user_a, v_pending_id, 'auto_entry', 1, timestamptz '2020-04-15 12:00:00+08'
  );

  insert into public.points_ledger (user_id, delta, status, source_type, source_id, occurred_at)
  values (v_user_a, 10, 'awarded', 'clothing_contribution', v_contrib_id, timestamptz '2020-04-15 12:00:00+08');

  -- 2020-05-02（非 1 日），由于 2020-04 尚未冻结，应自动补冻结
  if private_db2.freeze_previous_month_if_due(v_day2_run) < 1 then
    raise exception 'DB22_ASSERT: day-2 catch-up freeze did not run for unfrozen previous month';
  end if;

  -- 再次在非 1 日调用时，由于 2020-04 已冻结，应保持 no-op 返回 0
  if private_db2.freeze_previous_month_if_due(v_day2_run) <> 0 then
    raise exception 'DB22_ASSERT: day-2 freeze did not no-op after month was already frozen';
  end if;

  -- 2020-05-02（非 1 日），由于 2020-05 尚未完成轮换，应自动补轮换
  v_rotate_res := private_db2.rotate_monthly_admins_if_due(v_day2_run);
  if (v_rotate_res->>'status') <> 'completed' then
    raise exception 'DB22_ASSERT: day-2 catch-up rotation failed: %', v_rotate_res;
  end if;

  -- 再次在非 1 日调用时，由于 2020-05 已有轮换候选快照，应返回 not_due
  v_rotate_res := private_db2.rotate_monthly_admins_if_due(v_day2_run);
  if (v_rotate_res->>'status') <> 'not_due' then
    raise exception 'DB22_ASSERT: day-2 rotation did not return not_due after completion: %', v_rotate_res;
  end if;
end;
$$;

select 'passed' as db22_p0_security_hardening;

rollback;
