-- FRD Lab Hub: reporting, blocking and account deletion (needed for the App Store). Run after notifications.sql.
-- Safe to run again.
--
-- What it adds
--   content_reports      what members report in Discussion; admins read and close them
--   blocks               people whose posts a member no longer wants to see; private to that member
--   delete_my_account()  a member removes their own account and everything that belongs only to them
-- A small word filter refuses abusive posts before they are saved.

create table if not exists public.content_reports (
  id uuid primary key default gen_random_uuid(),
  reporter uuid default auth.uid() references public.profiles(id) on delete set null,
  kind text not null check (kind in ('topic','comment')),
  target_id text not null check (length(target_id) <= 200),
  author uuid references public.profiles(id) on delete cascade,
  excerpt text not null default '',
  reason text not null check (length(reason) between 1 and 500),
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  closed_by uuid references public.profiles(id) on delete set null
);
create unique index if not exists content_reports_once on public.content_reports(reporter, kind, target_id) where closed_at is null;

create table if not exists public.blocks (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, blocked_id),
  check (user_id <> blocked_id)
);

alter table public.content_reports enable row level security;
alter table public.blocks enable row level security;
revoke all on public.content_reports, public.blocks from anon, authenticated;
grant select on public.content_reports to authenticated;          -- added and closed through functions only
grant select, insert, delete on public.blocks to authenticated;

drop policy if exists content_reports_read on public.content_reports;
create policy content_reports_read on public.content_reports for select to authenticated using (public.is_admin());
drop policy if exists blocks_read on public.blocks;
drop policy if exists blocks_insert on public.blocks;
drop policy if exists blocks_delete on public.blocks;
create policy blocks_read on public.blocks for select to authenticated using (user_id = auth.uid());
create policy blocks_insert on public.blocks for insert to authenticated with check (user_id = auth.uid() and public.is_active());
create policy blocks_delete on public.blocks for delete to authenticated using (user_id = auth.uid());

-- These three answer "true": the iPhone web view was seen waiting forever for an answer without content.
drop function if exists public.report_content(text, text, text), public.close_report(uuid), public.delete_my_account();

-- The author and the excerpt are read from the post itself, so a report cannot misquote anyone.
create or replace function public.report_content(p_kind text, p_id text, p_reason text) returns boolean
language plpgsql security definer set search_path = public as $$
declare a uuid; x text;
begin
  if not public.is_active() then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_kind = 'topic' then select created_by, title || E'\n' || body into a, x from public.topics where id = p_id;
  elsif p_kind = 'comment' then select created_by, body into a, x from public.comments where id = p_id;
  end if;
  if a is null then raise exception 'This post no longer exists.'; end if;
  insert into public.content_reports (reporter, kind, target_id, author, excerpt, reason)
  values (auth.uid(), p_kind, p_id, a, left(x, 500), left(coalesce(nullif(trim(p_reason), ''), 'No reason given'), 500))
  on conflict (reporter, kind, target_id) where closed_at is null do nothing;
  if found then
    begin
      perform public.notify_people(public.lab_people('admin'), 'report', 'A post was reported', left(x, 120), '#discussion', null);
    exception when others then raise warning 'report notice: %', sqlerrm; end;
  end if;
  return true;
end $$;

create or replace function public.close_report(p_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'not allowed' using errcode = '42501'; end if;
  update public.content_reports set closed_at = now(), closed_by = auth.uid() where id = p_id and closed_at is null;
  return true;
end $$;

-- Whole words only, Vietnamese and English. Admins handle the rest through reports.
create or replace function public.refuse_abuse() returns trigger
language plpgsql set search_path = public as $$
declare t text := lower(coalesce(to_jsonb(new)->>'title', '') || ' ' || coalesce(to_jsonb(new)->>'body', ''));
begin
  if t ~ '(^|[^[:alnum:]])(fuck(ing|er|ers|ed)?|motherfucker|cunt|bitch(es)?|nigg(er|a)s?|faggots?|kill yourself|địt|đụ má|đụ mẹ|đĩ|lồn|cặc|đcm|đkm|vcl|óc chó)([^[:alnum:]]|$)' then
    raise exception 'This post contains words that are not allowed in the lab. Please rephrase it.';
  end if;
  return new;
end $$;
drop trigger if exists refuse_abuse on public.topics;
create trigger refuse_abuse before insert or update of title, body on public.topics for each row execute function public.refuse_abuse();
drop trigger if exists refuse_abuse on public.comments;
create trigger refuse_abuse before insert or update of body on public.comments for each row execute function public.refuse_abuse();

-- A task or project outlives the person who made it. guard_project_task() puts the old author back on every
-- update, so this runs after it (triggers run in name order) and clears an author whose account is gone.
create or replace function public.clear_gone_author() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.created_by is not null and not exists (select 1 from public.profiles where id = new.created_by) then new.created_by := null; end if;
  return new;
end $$;
drop trigger if exists zz_clear_gone_author on public.projects;
create trigger zz_clear_gone_author before update on public.projects for each row execute function public.clear_gone_author();
drop trigger if exists zz_clear_gone_author on public.project_tasks;
create trigger zz_clear_gone_author before update on public.project_tasks for each row execute function public.clear_gone_author();

-- The site asks for the password again before calling this. Every table that holds personal work
-- refers to the profile with "on delete cascade", so removing the account removes the work too.
create or replace function public.delete_my_account() returns boolean
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'not allowed' using errcode = '42501'; end if;
  if exists (select 1 from public.profiles where id = me and role = 'admin')
     and (select count(*) from public.profiles where role = 'admin') <= 1 then
    raise exception 'You are the only admin. Make someone else admin first, then delete your account.';
  end if;
  update public.project_tasks set assignees = array_remove(assignees, me) where me = any(assignees);
  -- From here on this counts as a server action, so the "who did this" triggers do not get in the way.
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  delete from auth.users where id = me;
  return true;
end $$;

revoke execute on function public.report_content(text, text, text), public.close_report(uuid), public.delete_my_account() from public, anon;
grant execute on function public.report_content(text, text, text), public.close_report(uuid), public.delete_my_account() to authenticated;

-- Members with someone blocked should not hear about that person's replies either.
create or replace function public.drop_blocked_notice() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'reply' and auth.uid() is not null
     and exists (select 1 from public.blocks where user_id = new.user_id and blocked_id = auth.uid()) then return null; end if;
  return new;
end $$;
drop trigger if exists drop_blocked_notice on public.notifications;
create trigger drop_blocked_notice before insert on public.notifications for each row execute function public.drop_blocked_notice();
