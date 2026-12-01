-- McCrackLOOP: allow identities from the existing McCrack Chat Auth project.
-- Run in the NEW McCrackLOOP Supabase project's SQL Editor after the original setup SQL.
-- This removes foreign keys to Loop's own auth.users and points social records to Loop profiles.
-- Requests are authenticated by the Edge Function against the original McCrack Auth project.

drop trigger if exists loop_auth_user_profile on auth.users;
drop function if exists public.loop_create_profile_for_user();

do $$
declare
  item record;
begin
  -- The Loop profiles table is now a local mirror keyed by the original McCrack user UUID.
  for item in
    select conrelid::regclass as table_name, conname
    from pg_constraint
    where contype = 'f'
      and confrelid = 'auth.users'::regclass
      and conrelid <> 'public.profiles'::regclass
  loop
    execute format('alter table %s drop constraint %I', item.table_name, item.conname);
  end loop;

  -- Recreate references to public.profiles for all columns formerly linked to auth.users.
  -- The columns retain their UUID type and names.
  for item in
    select table_schema, table_name, column_name
    from information_schema.key_column_usage
    where false
  loop
    null;
  end loop;

  -- Explicitly restore the relationships used by the Loop schema.
  alter table public.user_preferences add constraint loop_user_preferences_profile_fk
    foreign key (user_id) references public.profiles(id) on delete cascade;
  alter table public.follows add constraint loop_follows_follower_profile_fk
    foreign key (follower_id) references public.profiles(id) on delete cascade;
  alter table public.follows add constraint loop_follows_following_profile_fk
    foreign key (following_id) references public.profiles(id) on delete cascade;
  alter table public.friend_requests add constraint loop_friend_sender_profile_fk
    foreign key (sender_id) references public.profiles(id) on delete cascade;
  alter table public.friend_requests add constraint loop_friend_recipient_profile_fk
    foreign key (recipient_id) references public.profiles(id) on delete cascade;
  alter table public.posts add constraint loop_posts_author_profile_fk
    foreign key (author_id) references public.profiles(id) on delete cascade;
  alter table public.post_likes add constraint loop_post_likes_user_profile_fk
    foreign key (user_id) references public.profiles(id) on delete cascade;
  alter table public.post_comments add constraint loop_post_comments_author_profile_fk
    foreign key (author_id) references public.profiles(id) on delete cascade;
end $$;

-- The Edge Function uses the private service role after independently validating
-- the user's access token against the original McCrack Auth project.
