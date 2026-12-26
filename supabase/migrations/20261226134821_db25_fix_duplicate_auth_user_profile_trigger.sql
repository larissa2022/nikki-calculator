-- DB-25: 修复 auth.users 重复 profile 触发器并加固 handle_new_user() 幂等性
-- 根因：生产库 auth.users 同时存在历史遗留的 on_auth_user_created 与基线 on_auth_user_created_profile 两个触发器，
-- 且 public.handle_new_user() 插入 public.profiles 未做 ON CONFLICT 幂等保护，导致新用户注册撞 profiles_pkey 回滚失败。

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, email, nickname, role, role_level, quota)
  values (
    new.id,
    new.email,
    pg_catalog.split_part(coalesce(new.email, ''), '@', 1),
    'user',
    0,
    30
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

revoke all on function public.handle_new_user() from public;
revoke all on function public.handle_new_user() from anon, authenticated;
grant execute on function public.handle_new_user() to service_role;

comment on function public.handle_new_user() is
  'auth.users 新建用户后幂等初始化 public.profiles（DB-25：空 search_path + ON CONFLICT DO NOTHING）。';

-- 清理历史遗留重复触发器，仅保留唯一标准触发器 on_auth_user_created_profile
drop trigger if exists on_auth_user_created on auth.users;
drop trigger if exists on_auth_user_created_profile on auth.users;

create trigger on_auth_user_created_profile
after insert on auth.users
for each row
execute function public.handle_new_user();
