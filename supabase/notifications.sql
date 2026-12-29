-- FRD Lab Hub: notifications. Run after schema.sql and projects.sql. Safe to run again.
--
-- What it adds
--   notifications        one row per person and event; the list behind the bell
--   notify_prefs         the kinds each person switched off
--   push_subscriptions   the phones and browsers that asked for notifications
--   push_config          the signing keys, created by the "push" Edge Function; nobody can read them from the site
-- Triggers add rows for important events. The Edge Function sends them to people's devices.
-- A failure in here never blocks the lab: every trigger catches its own errors.

-- pg_net calls the Edge Function; pg_cron sends reminders. Without them the list in the app still works.
do $$ begin create extension if not exists pg_net; exception when others then raise notice 'pg_net is not available: %', sqlerrm; end $$;
do $$ begin create extension if not exists pg_cron; exception when others then raise notice 'pg_cron is not available: %', sqlerrm; end $$;

-- ------------------------------------------------------------------
-- Tables
-- ------------------------------------------------------------------
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null,
  title text not null,
  body text not null default '',
  url text not null default '',
  dedupe text not null default gen_random_uuid()::text,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  sent_at timestamptz,
  attempts int not null default 0,
  unique (user_id, dedupe)
);
create index if not exists notifications_user on public.notifications(user_id, created_at desc);
create index if not exists notifications_unsent on public.notifications(created_at) where sent_at is null;

create table if not exists public.notify_prefs (
  user_id uuid primary key default auth.uid() references public.profiles(id) on delete cascade,
  off text[] not null default '{}' check (cardinality(off) <= 20)
);

create table if not exists public.push_subscriptions (
  endpoint text primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  p256dh text not null check (length(p256dh) between 80 and 100),
  auth text not null check (length(auth) between 16 and 40),
  created_at timestamptz not null default now(),
  -- Only the push services of real browsers, so the Edge Function can never be pointed at another address.
  constraint push_endpoint_host check (length(endpoint) < 2000 and endpoint ~
    '^https://(fcm\.googleapis\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*push\.services\.mozilla\.com|([a-z0-9-]+\.)*notify\.windows\.com)/')
);
create index if not exists push_subscriptions_user on public.push_subscriptions(user_id);

create table if not exists public.push_config (
  id int primary key default 1 check (id = 1),
  public_key text not null,
  private_jwk jsonb not null,
  function_url text not null
);

-- ------------------------------------------------------------------
-- Access rules
-- ------------------------------------------------------------------
alter table public.notifications enable row level security;
alter table public.notify_prefs enable row level security;
alter table public.push_subscriptions enable row level security;
alter table public.push_config enable row level security;   -- no policy: only the server reads it

revoke all on public.notifications, public.notify_prefs, public.push_subscriptions, public.push_config from anon, authenticated;
grant select, delete on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
grant select, insert, update on public.notify_prefs to authenticated;
grant select, delete on public.push_subscriptions to authenticated;   -- added through save_push() only

drop policy if exists notifications_read on public.notifications;
drop policy if exists notifications_update on public.notifications;
drop policy if exists notifications_delete on public.notifications;
create policy notifications_read on public.notifications for select to authenticated using (user_id = auth.uid() and public.is_active());
create policy notifications_update on public.notifications for update to authenticated using (user_id = auth.uid() and public.is_active()) with check (user_id = auth.uid());
create policy notifications_delete on public.notifications for delete to authenticated using (user_id = auth.uid() and public.is_active());
drop policy if exists notify_prefs_read on public.notify_prefs;
drop policy if exists notify_prefs_insert on public.notify_prefs;
drop policy if exists notify_prefs_update on public.notify_prefs;
create policy notify_prefs_read on public.notify_prefs for select to authenticated using (user_id = auth.uid());
create policy notify_prefs_insert on public.notify_prefs for insert to authenticated with check (user_id = auth.uid() and public.is_active());
create policy notify_prefs_update on public.notify_prefs for update to authenticated using (user_id = auth.uid() and public.is_active()) with check (user_id = auth.uid());
drop policy if exists push_subscriptions_read on public.push_subscriptions;
drop policy if exists push_subscriptions_delete on public.push_subscriptions;
create policy push_subscriptions_read on public.push_subscriptions for select to authenticated using (user_id = auth.uid());
create policy push_subscriptions_delete on public.push_subscriptions for delete to authenticated using (user_id = auth.uid());

-- A device belongs to whoever is signed in on it: saving it again moves it to the current person.
create or replace function public.save_push(p_endpoint text, p_p256dh text, p_auth text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_active() then raise exception 'not allowed' using errcode = '42501'; end if;
  insert into public.push_subscriptions (endpoint, user_id, p256dh, auth) values (p_endpoint, auth.uid(), p_p256dh, p_auth)
  on conflict (endpoint) do update set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth;
  -- Ten devices per person is plenty; the oldest go first.
  delete from public.push_subscriptions where user_id = auth.uid() and endpoint not in
    (select endpoint from public.push_subscriptions where user_id = auth.uid() order by created_at desc, endpoint limit 10)
    and endpoint <> p_endpoint;
end $$;

-- ------------------------------------------------------------------
-- Adding notifications (server side only)
-- ------------------------------------------------------------------
-- Leaves out the person who caused the event, inactive accounts, and anyone who switched this kind off.
create or replace function public.notify_people(p_users uuid[], p_kind text, p_title text, p_body text, p_url text, p_dedupe text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications (user_id, kind, title, body, url, dedupe)
  select p.id, p_kind, left(p_title, 160), left(coalesce(p_body, ''), 300), p_url, coalesce(p_dedupe, gen_random_uuid()::text)
  from public.profiles p left join public.notify_prefs n on n.user_id = p.id
  where p.id = any(p_users) and p.role <> 'inactive' and p.id is distinct from auth.uid()
    and not (p_kind = any(coalesce(n.off, '{}')))
  on conflict (user_id, dedupe) do nothing;
end $$;

create or replace function public.lab_people(p_role text default null) returns uuid[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from public.profiles where role <> 'inactive' and (p_role is null or role = p_role)
$$;

create or replace function public.person_name(u uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(nullif(trim(full_name), ''), 'A member') from public.profiles where id = u
$$;

create or replace function public.nice_day(d date) returns text
language sql immutable as $$ select trim(to_char(d, 'Dy')) || ' ' || extract(day from d)::int || '/' || extract(month from d)::int $$;

-- Grades and report text are never put in a notification, because phones show them on the lock screen.
create or replace function public.notify_event() returns trigger
language plpgsql security definer set search_path = public as $$
declare w text; added uuid[];
begin
  if tg_table_name = 'assignments' then
    if tg_op = 'INSERT' then
      perform notify_people(lab_people(), 'work', case new.kind when 'tl' then 'New discussion: ' when 'tlieu' then 'New material: ' else 'New assignment: ' end || new.title,
        case when new.due ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}' then 'Due ' || nice_day(left(new.due, 10)::date) || ' at ' || substr(new.due, 12, 5) else '' end, '#classroom');
    elsif new.due is distinct from old.due and new.due ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}' then
      perform notify_people(lab_people('member'), 'work', 'New deadline: ' || new.title, 'Now due ' || nice_day(left(new.due, 10)::date) || ' at ' || substr(new.due, 12, 5), '#classroom');
    end if;
  elsif tg_table_name = 'meetings' then
    if tg_op = 'DELETE' then
      if old.day >= local_today() then
        perform notify_people(lab_people(), 'meeting', 'Meeting cancelled: ' || old.title, 'It was planned for ' || nice_day(old.day) || coalesce(' at ' || nullif(old.start_time, ''), ''), '#meetings');
      end if;
    elsif new.day >= local_today() then
      w := nice_day(new.day) || coalesce(' at ' || nullif(new.start_time, ''), '') || coalesce(', ' || nullif(new.place, ''), '');
      if tg_op = 'INSERT' then perform notify_people(lab_people(), 'meeting', 'New meeting: ' || new.title, w, '#meetings');
      elsif (new.day, new.start_time, new.place) is distinct from (old.day, old.start_time, old.place) then
        perform notify_people(lab_people(), 'meeting', 'Meeting changed: ' || new.title, 'Now ' || w, '#meetings');
      end if;
    end if;
  elsif tg_table_name = 'settings' then
    if new.notice <> '' and new.notice is distinct from old.notice then
      perform notify_people(lab_people(), 'announce', 'Lab announcement', new.notice, '#overview');
    end if;
  elsif tg_table_name = 'grades' then
    if tg_op = 'INSERT' or (new.score, new.feedback) is distinct from (old.score, old.feedback) then
      perform notify_people(array[new.user_id], 'feedback', 'Your work has been graded', (select title from assignments where id = new.assignment_id), '#classroom');
    end if;
  elsif tg_table_name = 'report_feedback' then
    if new.body <> '' and (tg_op = 'INSERT' or new.body is distinct from old.body) then
      perform notify_people(array[new.user_id], 'feedback', 'New feedback on your weekly report', 'Week of ' || nice_day(new.week_start), '#progress');
    end if;
  elsif tg_table_name = 'directions' then
    if new.body <> '' and (tg_op = 'INSERT' or new.body is distinct from old.body) then
      perform notify_people(array[new.user_id], 'feedback', 'New research direction from your supervisor', 'Open Progress to read it.', '#progress');
    end if;
  elsif tg_table_name = 'project_tasks' then
    added := case when tg_op = 'INSERT' then new.assignees else array(select unnest(new.assignees) except select unnest(old.assignees)) end;
    if not new.done and cardinality(added) > 0 then
      perform notify_people(added, 'task', 'New task for you: ' || new.title,
        (select title from projects where id = new.project_id) || case when new.due_date is not null then ', due ' || nice_day(new.due_date) else '' end
          || coalesce('. From ' || person_name(auth.uid()), ''), '#projects');
    end if;
  elsif tg_table_name = 'comments' then
    if new.thread like 't:%' then
      perform notify_people(array(select created_by from topics where id = split_part(new.thread, ':', 3)), 'reply',
        person_name(new.created_by) || ' replied to your topic', (select title from topics where id = split_part(new.thread, ':', 3)), '#discussion');
    end if;
  elsif tg_table_name = 'reports' then
    perform notify_people(lab_people('admin'), 'report', person_name(new.user_id) || ' sent a weekly report', 'Week of ' || nice_day(new.week_start), '#progress', 'rep:' || new.user_id || ':' || new.week_start);
  elsif tg_table_name = 'submissions' then
    perform notify_people(lab_people('admin'), 'report', person_name(new.user_id) || ' submitted work', (select title from assignments where id = new.assignment_id), '#classroom', 'sub:' || new.user_id || ':' || new.assignment_id);
  end if;
  return null;
exception when others then
  raise warning 'notify_event on %: %', tg_table_name, sqlerrm;
  return null;
end $$;

do $$
declare x record;
begin
  for x in select * from (values ('assignments','insert or update'), ('meetings','insert or update or delete'), ('settings','update'),
      ('grades','insert or update'), ('report_feedback','insert or update'), ('directions','insert or update'),
      ('project_tasks','insert or update of assignees'), ('comments','insert'), ('reports','insert'), ('submissions','insert')) v(t, ev) loop
    execute format('drop trigger if exists notify_event on public.%I', x.t);
    execute format('create trigger notify_event after %s on public.%I for each row execute function public.notify_event()', x.ev, x.t);
  end loop;
end $$;

-- ------------------------------------------------------------------
-- Reminders (every ten minutes, Vietnam time)
-- ------------------------------------------------------------------
create or replace function public.notify_due(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = public as $$
declare t timestamp := p_now at time zone 'Asia/Ho_Chi_Minh'; h int := extract(hour from t); wk date := date_trunc('week', t)::date; r record;
begin
  for r in select m.* from meetings m where m.day between t::date and t::date + 1 and m.start_time ~ '^([01]\d|2[0-3]):[0-5]\d$'
      and m.day + m.start_time::time > t and m.day + m.start_time::time <= t + interval '60 minutes' loop
    perform notify_people(array(select unnest(lab_people()) except select user_id from rsvps where meeting_id = r.id and status = 'no'), 'meeting',
      'Starting at ' || r.start_time || ': ' || r.title, coalesce(nullif(r.place, ''), case when r.link <> '' then 'Online' else '' end), '#meetings', 'mt:' || r.id || ':' || r.day || ':' || r.start_time);
  end loop;
  if h between 8 and 20 then
    for r in select a.* from assignments a where a.kind = 'bt' and a.due ~ '^\d{4}-(0[1-9]|1[0-2])-([0-2]\d|3[01])T([01]\d|2[0-3]):[0-5]\d' loop
      begin
        if left(r.due, 16)::timestamp > t and left(r.due, 10)::date <= t::date + 1 then
          perform notify_people(array(select unnest(lab_people('member')) except select user_id from submissions where assignment_id = r.id), 'work',
            'Due soon: ' || r.title, 'Due ' || nice_day(left(r.due, 10)::date) || ' at ' || substr(r.due, 12, 5) || '. You have not submitted it yet.', '#classroom', 'due:' || r.id || ':' || r.due);
        end if;
      exception when datetime_field_overflow then null;   -- a date such as 31/2
      end;
    end loop;
    for r in select k.*, p.title as project from project_tasks k join projects p on p.id = k.project_id
        where not k.done and not p.archived and cardinality(k.assignees) > 0 and k.due_date between t::date and t::date + 1 loop
      perform notify_people(r.assignees, 'task', case when r.due_date = t::date then 'Due today: ' else 'Due tomorrow: ' end || r.title, r.project, '#projects', 'task:' || r.id || ':' || r.due_date);
    end loop;
  end if;
  if extract(isodow from t) = 6 and h between 19 and 20 then
    perform notify_people(array(select unnest(lab_people('member')) except select user_id from reports where week_start = wk), 'reminder',
      'Your weekly report is not sent yet', 'You can send it until Sunday.', '#progress', 'wk:' || wk);
  end if;
  delete from notifications where created_at < p_now - interval '90 days';
  perform poke_push();   -- also retries anything that could not be sent earlier
end $$;

-- ------------------------------------------------------------------
-- Sending
-- ------------------------------------------------------------------
create or replace function public.poke_push() returns void
language plpgsql security definer set search_path = public as $$
declare u text;
begin
  select function_url into u from push_config where id = 1;
  if u is not null and exists (select 1 from notifications where sent_at is null and attempts < 4 and created_at > now() - interval '6 hours') then
    perform net.http_post(url := u, body := '{"action":"flush"}'::jsonb, headers := '{"Content-Type":"application/json"}'::jsonb);
  end if;
exception when others then raise warning 'poke_push: %', sqlerrm;
end $$;

create or replace function public.notify_poke() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform poke_push(); return null; exception when others then return null; end $$;
drop trigger if exists notify_poke on public.notifications;
create trigger notify_poke after insert on public.notifications for each statement execute function public.notify_poke();

-- Hands the Edge Function a batch and marks it as sent, so two runs never send the same thing twice.
create or replace function public.claim_notifications(p_max int default 100)
returns table (id uuid, title text, body text, url text, kind text, endpoint text, p256dh text, auth text)
language plpgsql security definer set search_path = public as $$
begin
  return query with c as (
    select n.id from notifications n where n.sent_at is null and n.attempts < 4 and n.created_at > now() - interval '6 hours'
    order by n.created_at limit p_max for update skip locked
  ), u as (
    update notifications n set sent_at = now(), attempts = n.attempts + 1 from c where n.id = c.id returning n.*
  ) select u.id, u.title, u.body, u.url, u.kind, s.endpoint, s.p256dh, s.auth
    from u join profiles p on p.id = u.user_id and p.role <> 'inactive' and not p.must_change_password join push_subscriptions s on s.user_id = u.user_id;
end $$;

-- A reset password or a closed account also ends notifications on every device that was signed in.
-- The app adds the person's own device again when they sign in on it and it still allows notifications.
create or replace function public.drop_push_devices() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from push_subscriptions where user_id = new.id;
  return null;
exception when others then raise warning 'drop_push_devices: %', sqlerrm; return null;
end $$;
drop trigger if exists drop_push_devices on public.profiles;
create trigger drop_push_devices after update of role, must_change_password on public.profiles for each row
  when ((new.role = 'inactive' and old.role <> 'inactive') or (new.must_change_password and not old.must_change_password)) execute function public.drop_push_devices();

-- None of these can be called from the site, except save_push.
revoke execute on function public.notify_people(uuid[], text, text, text, text, text), public.lab_people(text), public.person_name(uuid),
  public.notify_due(timestamptz), public.poke_push(), public.claim_notifications(int), public.notify_event(), public.notify_poke(), public.drop_push_devices() from public, anon, authenticated;
revoke execute on function public.save_push(text, text, text) from public, anon;
grant execute on function public.save_push(text, text, text) to authenticated;
grant execute on function public.claim_notifications(int) to service_role;
grant select, insert, update, delete on public.push_config, public.push_subscriptions, public.notifications to service_role;

do $$ begin
  perform cron.unschedule('frd-reminders') where exists (select 1 from cron.job where jobname = 'frd-reminders');
  perform cron.schedule('frd-reminders', '*/10 * * * *', 'select public.notify_due()');
exception when others then raise notice 'Reminders are off (pg_cron): %', sqlerrm; end $$;

do $$ begin
  alter publication supabase_realtime add table public.notifications;
exception when duplicate_object or undefined_object then null; end $$;
notify pgrst, 'reload schema';
