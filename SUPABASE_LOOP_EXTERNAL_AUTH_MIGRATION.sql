-- McCrackLOOP: use the existing McCrack Chat Auth identities.
-- Run this in the NEW Loop project's SQL Editor after SUPABASE_LOOP_SETUP.sql.
-- The Edge Function validates the original McCrack access token before using service role.

drop trigger if exists loop_auth_user_profile on auth.users;
drop function if exists public.loop_create_profile_for_user();

do $$
declare
  item record;
  col_name text;
  delete_rule text;
  new_name text;
begin
  -- Remove every FK that points at Loop's own auth.users, including profiles.id.
  -- Keep each social table's UUID relationship but point it at the mirrored profiles table.
  for item in
    select c.oid, c.conrelid, c.conname, c.conkey, c.confdeltype,
           n.nspname as schema_name, t.relname as table_name
    from pg_constraint c
    join pg_class t on t.oid = c.conrelid
    join pg_namespace n on n.oid = t.relnamespace
    where c.contype = 'f'
      and c.confrelid = 'auth.users'::regclass
      and n.nspname = 'public'
  loop
    if item.table_name <> 'profiles' then
      select a.attname into col_name
      from pg_attribute a
      where a.attrelid = item.conrelid and a.attnum = item.conkey[1];

      delete_rule := case item.confdeltype
        when 'n' then 'set null'
        when 'c' then 'cascade'
        when 'd' then 'set default'
        when 'r' then 'restrict'
        else 'no action'
      end;
      new_name := left('loop_external_' || item.conname, 60);
    end if;

    execute format('alter table %s drop constraint %I', item.conrelid::regclass, item.conname);

    if item.table_name <> 'profiles' then
      execute format(
        'alter table %s add constraint %I foreign key (%I) references public.profiles(id) on delete %s',
        item.conrelid::regclass, new_name, col_name, delete_rule
      );
    end if;
  end loop;
end $$;

-- The profiles.id column intentionally remains a plain UUID primary key.
-- The Edge Function upserts a profile after validating the user against McCrack Auth.
