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
  status text not null default 'not_started' check (status in ('not_started', 'in_progress', 'submitted', 'needs_revision', 'approved')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);

create index if not exists tasks_workspace_due_idx on public.tasks (workspace_id, due_date);
create index if not exists tasks_assignee_idx on public.tasks (assignee_id);

alter table public.tasks drop constraint if exists tasks_status_check;
update public.tasks set status = case status when 'done' then 'approved' else 'in_progress' end
where status in ('todo', 'done');
alter table public.tasks alter column status set default 'not_started';
alter table public.tasks add constraint tasks_status_check
  check (status in ('not_started', 'in_progress', 'submitted', 'needs_revision', 'approved'));

create table if not exists public.task_submissions (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  storage_path text,
  drive_url text,
  file_name text,
  mime_type text,
  file_size bigint,
  submitted_at timestamptz not null default now(),
  constraint task_submissions_one_source_check check (num_nonnulls(storage_path, drive_url) = 1),
  constraint task_submissions_file_metadata_check check (
    (storage_path is null and file_name is null and mime_type is null and file_size is null)
    or (storage_path is not null and file_name is not null and mime_type is not null and file_size >= 0)
  ),
  unique (task_id, user_id)
);

create index if not exists task_submissions_task_idx on public.task_submissions (task_id, submitted_at desc);

create table if not exists public.task_comments (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);

create index if not exists task_comments_task_idx on public.task_comments (task_id, created_at);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  task_id uuid references public.tasks(id) on delete cascade,
  kind text not null check (kind in ('assigned', 'due_soon', 'submission')),
  title text not null,
  body text not null,
  dedupe_key text not null unique,
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create index if not exists notifications_recipient_idx on public.notifications (recipient_id, created_at desc);

insert into storage.buckets (id, name, public, file_size_limit)
values ('task-submissions', 'task-submissions', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = 52428800;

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

create or replace function public.is_workspace_owner(target_workspace_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = target_workspace_id and wm.user_id = auth.uid() and wm.role = 'owner'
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

create or replace function public.notify_task_assignment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.assignee_id is not null and new.assignee_id is distinct from auth.uid()
     and (tg_op = 'INSERT' or new.assignee_id is distinct from old.assignee_id) then
    insert into public.notifications (recipient_id, task_id, kind, title, body, dedupe_key)
    values (
      new.assignee_id,
      new.id,
      'assigned',
      'ได้รับมอบหมายงาน',
      'คุณได้รับมอบหมายงาน: ' || new.title,
      'assigned:' || new.id::text || ':' || new.assignee_id::text || ':' || extract(epoch from clock_timestamp())::text
    );
  end if;
  return new;
end;
$$;

drop trigger if exists tasks_assignment_notification on public.tasks;
create trigger tasks_assignment_notification
  after insert or update of assignee_id on public.tasks
  for each row execute function public.notify_task_assignment();

create or replace function public.notify_new_submission()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  task_title text;
  member_row record;
begin
  select t.title into task_title from public.tasks t where t.id = new.task_id;
  for member_row in
    select wm.user_id
    from public.tasks t
    join public.workspace_members wm on wm.workspace_id = t.workspace_id
    where t.id = new.task_id and wm.user_id <> new.user_id
  loop
    insert into public.notifications (recipient_id, task_id, kind, title, body, dedupe_key)
    values (
      member_row.user_id,
      new.task_id,
      'submission',
      'มีสมาชิกส่งงานแล้ว',
      'มีการส่งงาน: ' || task_title,
      'submission:' || new.id::text || ':' || new.submitted_at::text || ':' || member_row.user_id::text
    ) on conflict (dedupe_key) do nothing;
  end loop;
  update public.tasks
  set status = 'submitted'
  where id = new.task_id and status <> 'approved';
  return new;
end;
$$;

create or replace function public.guard_task_review_status()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status is distinct from old.status then
    if new.status in ('approved', 'needs_revision') and not exists (
      select 1 from public.workspace_members wm
      where wm.workspace_id = new.workspace_id and wm.user_id = auth.uid() and wm.role = 'owner'
    ) then
      raise exception 'เฉพาะหัวหน้ากลุ่มเท่านั้นที่ตรวจผ่านหรือขอแก้ไขงานได้';
    end if;

    if new.status in ('not_started', 'in_progress')
       and new.assignee_id is distinct from auth.uid()
       and not exists (
         select 1 from public.workspace_members wm
         where wm.workspace_id = new.workspace_id and wm.user_id = auth.uid() and wm.role = 'owner'
       ) then
      raise exception 'เปลี่ยนสถานะได้เฉพาะงานที่รับผิดชอบ';
    end if;
  end if;

  if new.status = 'submitted' and not exists (
    select 1 from public.task_submissions ts where ts.task_id = new.id and ts.user_id = auth.uid()
  ) then
    raise exception 'ต้องมีไฟล์หรือลิงก์ส่งงานก่อน';
  end if;

  return new;
end;
$$;

drop trigger if exists tasks_review_status_guard on public.tasks;
create trigger tasks_review_status_guard
  before update of status on public.tasks
  for each row execute function public.guard_task_review_status();

drop trigger if exists submissions_notification on public.task_submissions;
create trigger submissions_notification
  after insert or update on public.task_submissions
  for each row execute function public.notify_new_submission();

create or replace function public.create_due_notifications()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  inserted_count integer;
begin
  insert into public.notifications (recipient_id, task_id, kind, title, body, dedupe_key)
  select
    t.assignee_id,
    t.id,
    'due_soon',
    'งานใกล้ถึงกำหนดส่ง',
    'งาน "' || t.title || '" ครบกำหนด ' || to_char(t.due_date, 'DD/MM/YYYY'),
    'due:' || t.id::text || ':' || t.assignee_id::text || ':' || t.due_date::text
  from public.tasks t
  where t.assignee_id = auth.uid()
    and t.due_date between current_date and current_date + 1
    and t.status in ('not_started', 'in_progress', 'needs_revision')
  on conflict (dedupe_key) do nothing;
  get diagnostics inserted_count = row_count;
  return inserted_count;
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
revoke all on function public.is_workspace_owner(uuid) from public;
revoke all on function public.are_workspace_peers(uuid) from public;
revoke all on function public.is_task_workspace_member(uuid) from public;
revoke all on function public.handle_new_user() from public;
revoke all on function public.set_display_name(text) from public;
revoke all on function public.create_workspace(text) from public;
grant execute on function public.is_workspace_member(uuid) to authenticated;
grant execute on function public.is_workspace_owner(uuid) to authenticated;
grant execute on function public.are_workspace_peers(uuid) to authenticated;
grant execute on function public.is_task_workspace_member(uuid) to authenticated;
grant execute on function public.set_display_name(text) to authenticated;
grant execute on function public.create_workspace(text) to authenticated;
grant execute on function public.create_due_notifications() to authenticated;

grant select on public.profiles, public.workspaces, public.workspace_members, public.tasks, public.time_entries to authenticated;
grant insert, update, delete on public.tasks to authenticated;
grant insert, update on public.time_entries to authenticated;
grant select, insert, update, delete on public.task_submissions to authenticated;
grant select, insert on public.task_comments to authenticated;
grant select, update on public.notifications to authenticated;

alter table public.profiles enable row level security;
alter table public.workspaces enable row level security;
alter table public.workspace_members enable row level security;
alter table public.tasks enable row level security;
alter table public.time_entries enable row level security;
alter table public.workspace_invites enable row level security;
alter table public.task_submissions enable row level security;
alter table public.task_comments enable row level security;
alter table public.notifications enable row level security;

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
drop policy if exists "Owners can delete workspace tasks" on public.tasks;
create policy "Owners can delete workspace tasks" on public.tasks
  for delete to authenticated using (public.is_workspace_owner(workspace_id));

drop policy if exists "Members can read task submissions" on public.task_submissions;
create policy "Members can read task submissions" on public.task_submissions
  for select to authenticated using (public.is_task_workspace_member(task_id));

drop policy if exists "Members can submit their own work" on public.task_submissions;
create policy "Members can submit their own work" on public.task_submissions
  for insert to authenticated with check (user_id = auth.uid() and public.is_task_workspace_member(task_id));

drop policy if exists "Members can update their own submission" on public.task_submissions;
create policy "Members can update their own submission" on public.task_submissions
  for update to authenticated using (user_id = auth.uid() and public.is_task_workspace_member(task_id))
  with check (user_id = auth.uid() and public.is_task_workspace_member(task_id));

drop policy if exists "Members can delete their own submission" on public.task_submissions;
create policy "Members can delete their own submission" on public.task_submissions
  for delete to authenticated using (user_id = auth.uid() and public.is_task_workspace_member(task_id));

drop policy if exists "Members can read task comments" on public.task_comments;
create policy "Members can read task comments" on public.task_comments
  for select to authenticated using (public.is_task_workspace_member(task_id));

drop policy if exists "Members can comment on workspace tasks" on public.task_comments;
create policy "Members can comment on workspace tasks" on public.task_comments
  for insert to authenticated with check (user_id = auth.uid() and public.is_task_workspace_member(task_id));

drop policy if exists "Members can read their notifications" on public.notifications;
create policy "Members can read their notifications" on public.notifications
  for select to authenticated using (recipient_id = auth.uid());

drop policy if exists "Members can update their notifications" on public.notifications;
create policy "Members can update their notifications" on public.notifications
  for update to authenticated using (recipient_id = auth.uid()) with check (recipient_id = auth.uid());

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

drop policy if exists "Members can read task submission files" on storage.objects;
create policy "Members can read task submission files" on storage.objects
  for select to authenticated using (
    bucket_id = 'task-submissions'
    and public.is_task_workspace_member(((storage.foldername(name))[2])::uuid)
  );

drop policy if exists "Members can upload their task submission files" on storage.objects;
create policy "Members can upload their task submission files" on storage.objects
  for insert to authenticated with check (
    bucket_id = 'task-submissions'
    and ((storage.foldername(name))[3]) = auth.uid()::text
    and public.is_task_workspace_member(((storage.foldername(name))[2])::uuid)
  );

drop policy if exists "Members can update their task submission files" on storage.objects;
create policy "Members can update their task submission files" on storage.objects
  for update to authenticated using (
    bucket_id = 'task-submissions'
    and ((storage.foldername(name))[3]) = auth.uid()::text
    and public.is_task_workspace_member(((storage.foldername(name))[2])::uuid)
  ) with check (
    bucket_id = 'task-submissions'
    and ((storage.foldername(name))[3]) = auth.uid()::text
    and public.is_task_workspace_member(((storage.foldername(name))[2])::uuid)
  );

drop policy if exists "Members can delete their task submission files" on storage.objects;
create policy "Members can delete their task submission files" on storage.objects
  for delete to authenticated using (
    bucket_id = 'task-submissions'
    and (
      ((storage.foldername(name))[3]) = auth.uid()::text
      or public.is_workspace_owner((
        select t.workspace_id from public.tasks t where t.id = ((storage.foldername(name))[2])::uuid
      ))
    )
    and public.is_task_workspace_member(((storage.foldername(name))[2])::uuid)
  );

revoke all on function public.notify_task_assignment() from public;
revoke all on function public.notify_new_submission() from public;
revoke all on function public.guard_task_review_status() from public;
revoke all on function public.create_due_notifications() from public;

do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tasks') then
    alter publication supabase_realtime add table public.tasks;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'time_entries') then
    alter publication supabase_realtime add table public.time_entries;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'task_submissions') then
    alter publication supabase_realtime add table public.task_submissions;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'task_comments') then
    alter publication supabase_realtime add table public.task_comments;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'notifications') then
    alter publication supabase_realtime add table public.notifications;
  end if;
end;
$$;