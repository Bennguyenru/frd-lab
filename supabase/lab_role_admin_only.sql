-- Only admins may change a member's lab role (Member, Team lead, Lab secretary).
-- Run once in Supabase: SQL Editor > New query > paste > Run. Safe to run again. No stored data changes.
-- Same code as in schema.sql.
begin;

create or replace function public.protect_profile() returns trigger
language plpgsql security definer set search_path = public as $$
declare h text; t timestamptz;
begin
  if auth.uid() is null then return new; end if;            -- SQL editor or server function
  if not public.is_admin() then
    new.role := old.role;
    new.lab_role := old.lab_role;
    new.email := old.email;
    if new.must_change_password and not old.must_change_password then
      new.must_change_password := false;                     -- only admins hand out temporary passwords
    elsif old.must_change_password and not new.must_change_password then
      select pw_hash, issued_at into h, t from public.temp_passwords where user_id = old.id;
      if t is null or t < now() - interval '72 hours' then raise exception 'temp_expired'; end if;
      if (select encrypted_password from auth.users where id = old.id) is not distinct from h then
        raise exception 'pw_unchanged';
      end if;
    end if;
  elsif old.role = 'admin' and new.role <> 'admin'
        and (select count(*) from public.profiles where role = 'admin') <= 1 then
    raise exception 'The lab needs at least one admin. Make someone else admin first.';
  end if;
  new.id := old.id;
  new.created_at := old.created_at;
  return new;
end $$;

create or replace function public.audit_role_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.role is distinct from old.role then
    insert into public.admin_audit (actor, action, target, detail)
    values (auth.uid(), 'role_change', new.id, old.role || ' -> ' || new.role);
  end if;
  if new.lab_role is distinct from old.lab_role then
    insert into public.admin_audit (actor, action, target, detail)
    values (auth.uid(), 'lab_role_change', new.id, old.lab_role || ' -> ' || new.lab_role);
  end if;
  return null;
end $$;
drop trigger if exists audit_role_change on public.profiles;
create trigger audit_role_change after update of role, lab_role on public.profiles
  for each row execute function public.audit_role_change();

commit;
