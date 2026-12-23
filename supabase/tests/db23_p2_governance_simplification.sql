begin;

-- DB-23 (P2-A) 社区自治极简规则全流程事务回归测试（结束时 ROLLBACK，零持久残留）

do $$
declare
  v_u1 uuid := 'db230000-0000-4000-8000-000000000001'::uuid;
  v_u2 uuid := 'db230000-0000-4000-8000-000000000002'::uuid;
  v_u3 uuid := 'db230000-0000-4000-8000-000000000003'::uuid;
  v_u4 uuid := 'db230000-0000-4000-8000-000000000004'::uuid;
  v_m1 uuid := 'db230000-0000-4000-8000-000000000011'::uuid;
  v_m2 uuid := 'db230000-0000-4000-8000-000000000012'::uuid;
  v_m3 uuid := 'db230000-0000-4000-8000-000000000013'::uuid;
  v_m4 uuid := 'db230000-0000-4000-8000-000000000014'::uuid;
  v_super uuid := 'db230000-0000-4000-8000-000000000099'::uuid;
  v_t1 uuid;
  v_t2 uuid;
  v_t3 uuid;
  v_t4 uuid;
  v_scores jsonb := '{"华丽":100,"优雅":100,"成熟":100,"性感":100,"保暖":100,"简约":0,"活泼":0,"可爱":0,"清纯":0,"清凉":0}'::jsonb;
  v_res jsonb;
  v_clothes_id text;
  v_clothes_id2 text;
  v_pending_id bigint;
  v_req_id uuid;
  v_action_id uuid;
  v_cnt bigint;
  v_name text;
  v_pts bigint;
begin
  -- 0. 安全边界断言：新增 5 表必须启用强制 RLS 且客户端零直写权限
  if exists (
    select 1 from information_schema.role_table_grants
    where table_schema = 'public'
      and table_name in (
        'unified_review_checks', 'unified_review_actions',
        'unified_permanent_blocks', 'unified_permanent_block_signatures',
        'admin_removal_votes'
      )
      and grantee in ('anon', 'authenticated')
  ) then
    raise exception 'DB23_ASSERT: client has direct table grant on P2 governance tables';
  end if;

  -- 准备测试用户与档案
  insert into auth.users (id, email, aud, role, raw_user_meta_data, created_at, updated_at)
  values
    (v_u1, 'db23-u1@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_u2, 'db23-u2@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_u3, 'db23-u3@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_u4, 'db23-u4@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_m1, 'db23-m1@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_m2, 'db23-m2@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_m3, 'db23-m3@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_m4, 'db23-m4@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now()),
    (v_super, 'db23-super@example.test', 'authenticated', 'authenticated', '{}'::jsonb, now(), now())
  on conflict (id) do nothing;

  insert into public.profiles (id, email, nickname, username, role, role_level)
  values
    (v_u1, 'db23-u1@example.test', 'U1', 'db23_u1', 'user', 0),
    (v_u2, 'db23-u2@example.test', 'U2', 'db23_u2', 'user', 0),
    (v_u3, 'db23-u3@example.test', 'U3', 'db23_u3', 'user', 0),
    (v_u4, 'db23-u4@example.test', 'U4', 'db23_u4', 'user', 0),
    (v_m1, 'db23-m1@example.test', 'M1', 'db23_m1', 'user', 0),
    (v_m2, 'db23-m2@example.test', 'M2', 'db23_m2', 'user', 0),
    (v_m3, 'db23-m3@example.test', 'M3', 'db23_m3', 'user', 0),
    (v_m4, 'db23-m4@example.test', 'M4', 'db23_m4', 'user', 0),
    (v_super, 'db23-super@example.test', 'Super', 'db23_super', 'super_admin', 2)
  on conflict (id) do update set role = excluded.role, role_level = excluded.role_level;

  -- 为 M1~M4 创建有效当月测试任期
  insert into public.admin_terms (user_id, source, reason, starts_at, scheduled_end_at, status)
  values (v_m1, 'manual', 'db23 test', now() - interval '1 hour', now() + interval '10 days', 'active')
  returning id into v_t1;
  insert into public.admin_terms (user_id, source, reason, starts_at, scheduled_end_at, status)
  values (v_m2, 'manual', 'db23 test', now() - interval '1 hour', now() + interval '10 days', 'active')
  returning id into v_t2;
  insert into public.admin_terms (user_id, source, reason, starts_at, scheduled_end_at, status)
  values (v_m3, 'manual', 'db23 test', now() - interval '1 hour', now() + interval '10 days', 'active')
  returning id into v_t3;
  insert into public.admin_terms (user_id, source, reason, starts_at, scheduled_end_at, status)
  values (v_m4, 'manual', 'db23 test', now() - interval '1 hour', now() + interval '10 days', 'active')
  returning id into v_t4;

  -- 模拟 U1 已有 10000 分（Lv4），验证后续提交不再产生任何 level_bonus 流水
  insert into private_db2.user_points_state (user_id, total_points)
  values (v_u1, 10000)
  on conflict (user_id) do update set total_points = 10000;

  -- =====================================================================
  -- 场景 1：新部件 3 人一致自动入库（含纯散件），各得 +10，无 level_bonus
  -- =====================================================================
  execute 'set local role authenticated';

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.submit_clothing_contribution('DB23三连自动散件', '992301', '连衣裙', 5, v_scores, null, null, null, false);
  if coalesce((v_res->>'auto_approved')::boolean, false) then
    raise exception 'DB23_ASSERT: 1st submission should not auto approve';
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.submit_clothing_contribution('DB23三连自动散件', '992301', '连衣裙', 5, v_scores, null, null, null, false);
  if coalesce((v_res->>'auto_approved')::boolean, false) then
    raise exception 'DB23_ASSERT: 2nd submission should not auto approve';
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u3::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.submit_clothing_contribution('DB23三连自动散件', '992301', '连衣裙', 5, v_scores, null, null, null, false);
  if not coalesce((v_res->>'auto_approved')::boolean, false) then
    raise exception 'DB23_ASSERT: 3rd submission must auto approve, got %', v_res;
  end if;
  v_clothes_id := v_res->>'clothes_id';

  execute 'reset role';

  -- 验证 U1 获得恰好 +10 且无 level_bonus
  select coalesce(sum(delta), 0) into v_pts from public.points_ledger where user_id = v_u1;
  if v_pts <> 10 then
    raise exception 'DB23_ASSERT: Lv4 user U1 expected 10 points (no level bonus), got %', v_pts;
  end if;
  if exists (select 1 from public.points_ledger where user_id = v_u1 and source_type = 'level_bonus') then
    raise exception 'DB23_ASSERT: level_bonus should be disabled in P2';
  end if;

  -- =====================================================================
  -- 场景 2：1 人提交 + 2 人点“核对无误” = 3 人自动过，核对者最终通过后各得 +2
  -- =====================================================================
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.submit_clothing_contribution('DB23互助核对散件', '992302', '发型', 4, v_scores, null, null, null, false);
  v_pending_id := (v_res->>'pending_id')::bigint;

  -- 防自审：U1 不能核对自己提交的内容
  begin
    perform public.cast_review_check('clothes_new', 'clothes_pending:' || v_pending_id::text, 'confirm', null);
    raise exception 'DB23_ASSERT: submitter was allowed to confirm own pending';
  exception when sqlstate '42501' then null;
  end;

  -- U2 点核对无误（第 2 人，尚未通过，此时不应提前发分）
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.cast_review_check('clothes_new', 'clothes_pending:' || v_pending_id::text, 'confirm', null);
  if coalesce((v_res->>'auto_resolved')::boolean, false) or (v_res->>'confirm_count')::integer <> 2 then
    raise exception 'DB23_ASSERT: 2nd confirm unexpected result: %', v_res;
  end if;

  -- 同票幂等
  v_res := public.cast_review_check('clothes_new', 'clothes_pending:' || v_pending_id::text, 'confirm', null);
  if not coalesce((v_res->>'idempotent')::boolean, false) then
    raise exception 'DB23_ASSERT: duplicate confirm must be idempotent';
  end if;

  -- 不允许改票
  begin
    perform public.cast_review_check('clothes_new', 'clothes_pending:' || v_pending_id::text, 'flag', '尝试改票');
    raise exception 'DB23_ASSERT: changing verdict should be blocked';
  exception when sqlstate '42501' then null;
  end;

  execute 'reset role';
  select count(*) into v_cnt from public.points_ledger where user_id = v_u2 and source_type = 'review_check';
  if v_cnt <> 0 then
    raise exception 'DB23_ASSERT: review_check points must not be awarded before approval';
  end if;

  -- U3 点核对无误（第 3 人 → 自动入库并结算 U1 +10、U2 +2、U3 +2）
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u3::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.cast_review_check('clothes_new', 'clothes_pending:' || v_pending_id::text, 'confirm', null);
  if not coalesce((v_res->>'auto_resolved')::boolean, false) or v_res->>'status' <> 'approved' then
    raise exception 'DB23_ASSERT: 3rd confirm must auto approve, got %', v_res;
  end if;
  execute 'reset role';

  select coalesce(sum(delta), 0) into v_pts from public.points_ledger where user_id = v_u2 and source_type = 'review_check';
  if v_pts <> 2 then
    raise exception 'DB23_ASSERT: U2 expected +2 review_check points, got %', v_pts;
  end if;
  select coalesce(sum(delta), 0) into v_pts from public.points_ledger where user_id = v_u3 and source_type = 'review_check';
  if v_pts <> 2 then
    raise exception 'DB23_ASSERT: U3 expected +2 review_check points, got %', v_pts;
  end if;

  -- =====================================================================
  -- 场景 3：3 名普通用户点“有问题”自动退回且不发分
  -- =====================================================================
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.submit_suit_contribution('DB23三票退回套装');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform public.cast_review_check('suit_new', 'suit:DB23三票退回套装', 'flag', '名称有错别字');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u3::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform public.cast_review_check('suit_new', 'suit:DB23三票退回套装', 'flag', '同上');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u4::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.cast_review_check('suit_new', 'suit:DB23三票退回套装', 'flag', '确实错字');

  if v_res->>'status' <> 'rejected' or not coalesce((v_res->>'auto_resolved')::boolean, false) then
    raise exception 'DB23_ASSERT: 3 flags must auto reject, got %', v_res;
  end if;
  execute 'reset role';

  select count(*) into v_cnt from public.points_ledger where user_id = v_u4;
  if v_cnt <> 0 then
    raise exception 'DB23_ASSERT: flagging should not award points';
  end if;

  -- =====================================================================
  -- 场景 4：可选截图报错 + 管理员单人秒批（无事后倒扣）+ 其他管理员一键撤销还原
  -- =====================================================================
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u4::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.submit_correction_request_with_evidence(v_clothes_id, '{"name":"DB23纠错后名称"}'::jsonb, null, '测试无图纠错');
  v_req_id := (v_res->>'request_id')::uuid;

  -- 普通用户调用管理员审批必须被 42501 拒绝
  begin
    perform public.admin_review_action('correction', 'correction:' || v_req_id::text, 'approve', null);
    raise exception 'DB23_ASSERT: ordinary user allowed to call admin_review_action';
  exception when sqlstate '42501' then null;
  end;

  -- M1 单人秒批通过
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.admin_review_action('correction', 'correction:' || v_req_id::text, 'approve', '核对正确');
  v_action_id := (v_res->>'action_id')::uuid;

  execute 'reset role';
  select name into v_name from public.clothes where id = v_clothes_id;
  if v_name <> 'DB23纠错后名称' then
    raise exception 'DB23_ASSERT: correction approval did not update clothes name';
  end if;

  -- 核对 U4 获 +5，M1 获 +2，原贡献者 U1/U2/U3 无任何倒扣
  select coalesce(sum(delta), 0) into v_pts from public.points_ledger where user_id = v_u4;
  if v_pts <> 5 then
    raise exception 'DB23_ASSERT: correction reporter U4 expected +5, got %', v_pts;
  end if;
  select coalesce(sum(delta), 0) into v_pts from public.points_ledger where user_id = v_m1 and source_type = 'admin_review';
  if v_pts <> 2 then
    raise exception 'DB23_ASSERT: admin M1 expected +2, got %', v_pts;
  end if;
  if exists (select 1 from public.points_ledger where user_id in (v_u1, v_u2, v_u3) and source_type = 'reversal') then
    raise exception 'DB23_ASSERT: P2 must not auto-reverse original contributor points on correction';
  end if;

  -- 管事牵制：M1 不能撤销自己；M2 一键撤销恢复旧名称
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  begin
    perform public.revert_admin_review_decision(v_action_id, '尝试自撤');
    raise exception 'DB23_ASSERT: ordinary admin allowed to revert own decision';
  exception when sqlstate '42501' then null;
  end;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.revert_admin_review_decision(v_action_id, '发现名字改错了，立即还原');
  if v_res->>'status' <> 'reverted' then
    raise exception 'DB23_ASSERT: M2 revert failed: %', v_res;
  end if;

  execute 'reset role';
  select name into v_name from public.clothes where id = v_clothes_id;
  if v_name <> 'DB23三连自动散件' then
    raise exception 'DB23_ASSERT: clothes name not restored after revert, got %', v_name;
  end if;

  -- =====================================================================
  -- 场景 5：管理员撤销错误新建服装 → 软隐藏且允许重提同名服装
  -- =====================================================================
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.submit_clothing_contribution('DB23可撤销新衣', '992305', '鞋子', 3, v_scores, null, null, null, false);
  v_pending_id := (v_res->>'pending_id')::bigint;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.admin_review_action('clothes_new', 'clothes_pending:' || v_pending_id::text, 'approve', '误点通过');
  v_action_id := (v_res->>'action_id')::uuid;
  v_clothes_id2 := v_res->>'clothes_id';

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform public.revert_admin_review_decision(v_action_id, '误入库撤销');

  -- 前台查询应看不到被撤销的服装
  select count(*) into v_cnt from public.clothes where id = v_clothes_id2;
  if v_cnt <> 0 then
    raise exception 'DB23_ASSERT: reverted clothes still visible via RLS';
  end if;

  -- 允许重新提交同名服装
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.submit_clothing_contribution('DB23可撤销新衣', '992305', '鞋子', 3, v_scores, null, null, null, false);
  if (v_res->>'pending_id') is null then
    raise exception 'DB23_ASSERT: resubmission after revert failed';
  end if;

  -- =====================================================================
  -- 场景 6：永久删除/拉黑双签（2 名管理员确认，生效后禁止重提）
  -- =====================================================================
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform public.submit_suit_contribution('DB23恶意刷屏套装');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.admin_permanent_block('suit_new', 'suit:DB23恶意刷屏套装', '恶意灌水');
  if v_res->>'status' <> 'awaiting_cosign' or (v_res->>'signature_count')::integer <> 1 then
    raise exception 'DB23_ASSERT: 1st block sig should await cosign, got %', v_res;
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.admin_permanent_block('suit_new', 'suit:DB23恶意刷屏套装', null);
  if v_res->>'status' <> 'permanent_blocked' then
    raise exception 'DB23_ASSERT: 2nd block sig must execute permanent block, got %', v_res;
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_u2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  begin
    perform public.submit_suit_contribution('DB23恶意刷屏套装');
    raise exception 'DB23_ASSERT: permanently blocked suit was resubmitted';
  exception when sqlstate '42501' then null;
  end;

  -- =====================================================================
  -- 场景 7：管人牵制 —— 3 名其他有效管理员联名罢免 M1（不能自罢）
  -- =====================================================================
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  begin
    perform public.vote_remove_admin(v_t1, '尝试自罢');
    raise exception 'DB23_ASSERT: admin allowed to vote remove self';
  exception when sqlstate '42501' then null;
  end;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m2::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.vote_remove_admin(v_t1, '多次乱审');
  if v_res->>'status' <> 'voting' or (v_res->>'vote_count')::integer <> 1 then
    raise exception 'DB23_ASSERT: 1st removal vote unexpected: %', v_res;
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m3::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.vote_remove_admin(v_t1, '同意罢免');
  if v_res->>'status' <> 'voting' or (v_res->>'vote_count')::integer <> 2 then
    raise exception 'DB23_ASSERT: 2nd removal vote unexpected: %', v_res;
  end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m4::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  v_res := public.vote_remove_admin(v_t1, '第3票过半数罢免');
  if v_res->>'status' <> 'revoked' or (v_res->>'vote_count')::integer <> 3 then
    raise exception 'DB23_ASSERT: 3rd removal vote must revoke admin, got %', v_res;
  end if;

  -- M1 应立即丧失管理员审批权
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_m1::text, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  begin
    perform public.list_recent_admin_decisions(10);
    raise exception 'DB23_ASSERT: revoked admin M1 still accessed admin decisions';
  exception when sqlstate '42501' then null;
  end;

  execute 'reset role';

  -- =====================================================================
  -- 场景 8：月度自动产生前 5 管理员（无需 Lv2 / 无需 5 次行为）& 停用月榜 Lv4 体验
  -- =====================================================================
  insert into private_db2.points_leaderboard_months (month_start, frozen_at, row_count)
  values (date '2020-02-01', timestamptz '2020-03-01 00:05:00+08', 1)
  on conflict (month_start) do nothing;

  insert into private_db2.points_leaderboard_monthly_snapshots (month_start, user_id, points, leaderboard_rank, frozen_at)
  values (date '2020-02-01', v_u3, 10, 1, timestamptz '2020-03-01 00:05:00+08');

  -- 插入一条 2020-02 的单次正向流水（仅 1 次行为，累计 < 500 属 Lv0）
  update public.points_ledger
  set occurred_at = timestamptz '2020-02-15 12:00:00+08'
  where user_id = v_u3 and source_type = 'review_check';

  v_res := private_db2.rotate_monthly_admins_if_due(timestamptz '2020-03-01 00:10:00+08');
  if (v_res->>'granted')::integer < 1 then
    raise exception 'DB23_ASSERT: Lv0 user with 1 action should qualify under P2 monthly rotation, got %', v_res;
  end if;

  v_res := private_db2.refresh_monthly_lv4_experiences(timestamptz '2020-03-01 00:05:00+08');
  if v_res->>'status' <> 'disabled_by_p2' or (v_res->>'granted_count')::integer <> 0 then
    raise exception 'DB23_ASSERT: monthly lv4 experience must be disabled by P2, got %', v_res;
  end if;

  raise notice 'DB-23 P2-A ALL ASSERTIONS PASSED';
end $$;

rollback;
