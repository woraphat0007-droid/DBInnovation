create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default 'สมาชิก',
  created_at timestamptz not null default now()
);

create table if not exists public.workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.workspace_members (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  primary key (workspace_id, user_id)
);

create table if not exists public.tasks (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 160),
  category text not null default 'ทั่วไป',
  assignee_id uuid references public.profiles(id) on delete set null,
  due_date date not null,
  estimate_hours numeric(7, 2) not null default 1 check (estimate_hours > 0),
  priority text not null default 'กลาง' check (priority in ('สูง', 'กลาง', 'ต่ำ')),
  status text not null default 'todo' check (status in ('todo', 'done')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create index if not exists tasks_workspace_due_idx on public.tasks (workspace_id, due_date);
create index if not exists tasks_assignee_idx on public.tasks (assignee_id);

create table if not exists public.time_entries (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  check (ended_at is null or ended_at >= started_at)
);

create index if not exists time_entries_task_idx on public.time_entries (task_id, started_at);
create unique index if not exists time_entries_one_active_per_user_idx
  on public.time_entries (user_id) where ended_at is null;

create table if not exists public.workspace_invites (
  code text primary key check (code ~ '^[A-Z0-9]{6}$'),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete cascade,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

alter table public.workspace_invites
  drop constraint if exists workspace_invites_code_check;
delete from public.workspace_invites where code !~ '^[A-Z0-9]{6}$';
alter table public.workspace_invites
  add constraint workspace_invites_code_check check (code ~ '^[A-Z0-9]{6}$');

create or replace function public.is_workspace_member(target_workspace_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = target_workspace_id and wm.user_id = auth.uid()
  );
$$;

create or replace function public.are_workspace_peers(target_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.workspace_members mine
    join public.workspace_members peer using (workspace_id)
    where mine.user_id = auth.uid() and peer.user_id = target_user_id
  );
$$;

create or replace function public.is_task_workspace_member(target_task_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.tasks t
    join public.workspace_members wm on wm.workspace_id = t.workspace_id
    where t.id = target_task_id and wm.user_id = auth.uid()
  );
$$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  display_name text;
begin
  display_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
    split_part(coalesce(new.email, 'สมาชิก'), '@', 1)
  );

  insert into public.profiles (id, full_name)
  values (new.id, display_name)
  on conflict (id) do update set full_name = excluded.full_name;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created_groupflow on auth.users;
create trigger on_auth_user_created_groupflow
  after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.set_display_name(p_full_name text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  clean_name text := nullif(trim(p_full_name), '');
begin
  if auth.uid() is null then
    raise exception 'กรุณาเริ่ม session ใหม่';
  end if;
  if clean_name is null or char_length(clean_name) not between 1 and 80 then
    raise exception 'ชื่อต้องมีความยาว 1 ถึง 80 ตัวอักษร';
  end if;

  insert into public.profiles (id, full_name)
  values (auth.uid(), clean_name)
  on conflict (id) do update set full_name = excluded.full_name;
  return clean_name;
end;
$$;

create or replace function public.create_workspace(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  clean_name text := nullif(trim(p_name), '');
  new_workspace_id uuid;
begin
  if auth.uid() is null then
    raise exception 'กรุณาเริ่ม session ใหม่';
  end if;
  if clean_name is null or char_length(clean_name) not between 2 and 80 then
    raise exception 'ชื่อโปรเจกต์ต้องมีความยาว 2 ถึง 80 ตัวอักษร';
  end if;
  if not exists (select 1 from public.profiles p where p.id = auth.uid()) then
    raise exception 'ไม่พบโปรไฟล์ผู้ใช้';
  end if;

  insert into public.workspaces (name, created_by)
  values (clean_name, auth.uid())
  returning id into new_workspace_id;

  insert into public.workspace_members (workspace_id, user_id, role)
  values (new_workspace_id, auth.uid(), 'owner');
  return new_workspace_id;
end;
$$;

create or replace function public.join_workspace_by_code(p_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_workspace_id uuid;
  clean_code text := upper(trim(p_code));
begin
  if clean_code !~ '^[A-Z0-9]{6}$' then
    raise exception 'โค้ดเข้าร่วมต้องมี 6 ตัวอักษร';
  end if;

  select wi.workspace_id into target_workspace_id
  from public.workspace_invites wi
  where wi.code = clean_code and wi.expires_at > now();

  if target_workspace_id is null then
    raise exception 'รหัสเชิญไม่ถูกต้องหรือหมดอายุแล้ว';
  end if;

  insert into public.workspace_members (workspace_id, user_id, role)
  values (target_workspace_id, auth.uid(), 'member')
  on conflict (workspace_id, user_id) do nothing;

  return target_workspace_id;
end;
$$;

revoke all on function public.is_workspace_member(uuid) from public;
revoke all on function public.are_workspace_peers(uuid) from public;
revoke all on function public.is_task_workspace_member(uuid) from public;
revoke all on function public.handle_new_user() from public;
revoke all on function public.set_display_name(text) from public;
revoke all on function public.create_workspace(text) from public;
grant execute on function public.is_workspace_member(uuid) to authenticated;
grant execute on function public.are_workspace_peers(uuid) to authenticated;
grant execute on function public.is_task_workspace_member(uuid) to authenticated;
grant execute on function public.set_display_name(text) to authenticated;
grant execute on function public.create_workspace(text) to authenticated;

grant select on public.profiles, public.workspaces, public.workspace_members, public.tasks, public.time_entries to authenticated;
grant insert, update, delete on public.tasks to authenticated;
grant insert, update on public.time_entries to authenticated;

alter table public.profiles enable row level security;
alter table public.workspaces enable row level security;
alter table public.workspace_members enable row level security;
alter table public.tasks enable row level security;
alter table public.time_entries enable row level security;
alter table public.workspace_invites enable row level security;

drop policy if exists "Members can read peer profiles" on public.profiles;
create policy "Members can read peer profiles" on public.profiles
  for select to authenticated using (id = auth.uid() or public.are_workspace_peers(id));

drop policy if exists "Users can update their profile" on public.profiles;
create policy "Users can update their profile" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "Members can read their workspaces" on public.workspaces;
create policy "Members can read their workspaces" on public.workspaces
  for select to authenticated using (public.is_workspace_member(id));

drop policy if exists "Owners can rename their workspaces" on public.workspaces;
create policy "Owners can rename their workspaces" on public.workspaces
  for update to authenticated using (created_by = auth.uid()) with check (created_by = auth.uid());

drop policy if exists "Members can read workspace membership" on public.workspace_members;
create policy "Members can read workspace membership" on public.workspace_members
  for select to authenticated using (user_id = auth.uid() or public.is_workspace_member(workspace_id));

drop policy if exists "Members can read workspace tasks" on public.tasks;
create policy "Members can read workspace tasks" on public.tasks
  for select to authenticated using (public.is_workspace_member(workspace_id));

drop policy if exists "Members can create workspace tasks" on public.tasks;
create policy "Members can create workspace tasks" on public.tasks
  for insert to authenticated with check (
    public.is_workspace_member(workspace_id)
    and created_by = auth.uid()
    and (assignee_id is null or exists (
      select 1 from public.workspace_members wm
      where wm.workspace_id = tasks.workspace_id and wm.user_id = tasks.assignee_id
    ))
  );

drop policy if exists "Members can update workspace tasks" on public.tasks;
create policy "Members can update workspace tasks" on public.tasks
  for update to authenticated using (public.is_workspace_member(workspace_id)) with check (
    public.is_workspace_member(workspace_id)
    and (assignee_id is null or exists (
      select 1 from public.workspace_members wm
      where wm.workspace_id = tasks.workspace_id and wm.user_id = tasks.assignee_id
    ))
  );

drop policy if exists "Members can delete workspace tasks" on public.tasks;
create policy "Members can delete workspace tasks" on public.tasks
  for delete to authenticated using (public.is_workspace_member(workspace_id));

drop policy if exists "Members can read workspace time entries" on public.time_entries;
create policy "Members can read workspace time entries" on public.time_entries
  for select to authenticated using (public.is_task_workspace_member(task_id));

drop policy if exists "Members can start their own timers" on public.time_entries;
create policy "Members can start their own timers" on public.time_entries
  for insert to authenticated with check (user_id = auth.uid() and public.is_task_workspace_member(task_id));

drop policy if exists "Members can stop their own timers" on public.time_entries;
create policy "Members can stop their own timers" on public.time_entries
  for update to authenticated using (user_id = auth.uid() and public.is_task_workspace_member(task_id))
  with check (user_id = auth.uid() and public.is_task_workspace_member(task_id));

create or replace function public.create_workspace_invite(p_workspace_id uuid, p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_workspace_id uuid;
begin
  if p_code !~ '^[A-Z0-9]{6}$' then
    raise exception 'รหัสเชิญไม่ถูกต้อง';
  end if;

  if not public.is_workspace_member(p_workspace_id) then
    raise exception 'ไม่มีสิทธิ์เชิญสมาชิกเข้า workspace นี้';
  end if;

  insert into public.workspace_invites (code, workspace_id, created_by, expires_at)
  values (p_code, p_workspace_id, auth.uid(), now() + interval '7 days');
  return p_code;
end;
$$;

revoke all on function public.create_workspace_invite(uuid, text) from public;
revoke all on function public.join_workspace_by_code(text) from public;
grant execute on function public.create_workspace_invite(uuid, text) to authenticated;
grant execute on function public.join_workspace_by_code(text) to authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tasks') then
    alter publication supabase_realtime add table public.tasks;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'time_entries') then
    alter publication supabase_realtime add table public.time_entries;
  end if;
end;
$$;