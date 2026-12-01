-- McCrack Loop — isolated Supabase setup
-- IMPORTANT: Run this ONLY in a NEW, DEDICATED Supabase project for McCrack Loop.
-- Do not run this in the existing McCrack Chat project. Loop intentionally uses
-- its own public tables and storage buckets so it cannot alter Chat's data/policies.
--
-- Setup: Supabase Dashboard -> SQL Editor -> New query -> paste this entire file -> Run.
-- Then enable Realtime for: posts, post_comments, post_likes, notifications,
-- dm_messages, friend_requests, profiles, call_sessions, call_signals.
-- Auth URL settings must use the deployed McCrack Loop URL.
--
-- Browser clients must use the Supabase anon/publishable key only.
-- NEVER place a service_role/secret key in frontend code.

create extension if not exists pgcrypto;

-- ------------------------------------------------------------
-- Accounts and profile data (Auth users are managed by Supabase)
-- ------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique,
  display_name text not null default 'New Loop user',
  bio text not null default '',
  avatar_url text,
  banner_url text,
  website_url text,
  is_online boolean not null default false,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profiles_username_format check (username ~ '^[a-zA-Z0-9_.]{3,24}$'),
  constraint profiles_bio_length check (char_length(bio) <= 300)
);
alter table public.profiles enable row level security;
grant select on public.profiles to anon, authenticated;
grant insert, update on public.profiles to authenticated;
drop policy if exists "Loop profiles are publicly readable" on public.profiles;
create policy "Loop profiles are publicly readable" on public.profiles
  for select using (true);
drop policy if exists "Loop users create their own profile" on public.profiles;
create policy "Loop users create their own profile" on public.profiles
  for insert to authenticated with check (auth.uid() = id);
drop policy if exists "Loop users update their own profile" on public.profiles;
create policy "Loop users update their own profile" on public.profiles
  for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);

create or replace function public.loop_create_profile_for_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  wanted_username text;
begin
  wanted_username := lower(regexp_replace(
    coalesce(new.raw_user_meta_data ->> 'username',''),
    '[^a-zA-Z0-9_.]', '', 'g'
  ));
  if char_length(wanted_username) < 3 then
    wanted_username := 'loop_' || substr(replace(new.id::text,'-',''),1,12);
  else
    wanted_username := left(wanted_username,24);
  end if;

  insert into public.profiles(id, username, display_name)
  values (
    new.id,
    wanted_username,
    coalesce(nullif(new.raw_user_meta_data ->> 'display_name',''), 'New Loop user')
  )
  on conflict do nothing;

  -- If the chosen username already exists, use a unique ID-based fallback.
  if not exists (select 1 from public.profiles p where p.id = new.id) then
    insert into public.profiles(id, username, display_name)
    values (
      new.id,
      'loop_' || substr(replace(new.id::text,'-',''),1,12),
      coalesce(nullif(new.raw_user_meta_data ->> 'display_name',''), 'New Loop user')
    )
    on conflict (id) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists loop_auth_user_profile on auth.users;
create trigger loop_auth_user_profile
  after insert on auth.users
  for each row execute function public.loop_create_profile_for_user();

create table if not exists public.user_preferences (
  user_id uuid primary key references auth.users(id) on delete cascade,
  settings jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.user_preferences enable row level security;
grant select, insert, update on public.user_preferences to authenticated;
drop policy if exists "Loop users manage own preferences" on public.user_preferences;
create policy "Loop users manage own preferences" on public.user_preferences
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- ------------------------------------------------------------
-- Follows and friend requests
-- ------------------------------------------------------------
create table if not exists public.follows (
  follower_id uuid not null references auth.users(id) on delete cascade,
  following_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, following_id),
  constraint loop_no_self_follow check (follower_id <> following_id)
);
create index if not exists loop_follows_following_idx on public.follows(following_id, created_at desc);
alter table public.follows enable row level security;
grant select, insert, delete on public.follows to authenticated;
drop policy if exists "Loop follows are publicly readable" on public.follows;
create policy "Loop follows are publicly readable" on public.follows for select to authenticated using (true);
drop policy if exists "Loop users follow as themselves" on public.follows;
create policy "Loop users follow as themselves" on public.follows for insert to authenticated
  with check (auth.uid() = follower_id and follower_id <> following_id);
drop policy if exists "Loop users unfollow as themselves" on public.follows;
create policy "Loop users unfollow as themselves" on public.follows for delete to authenticated
  using (auth.uid() = follower_id);

create table if not exists public.friend_requests (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted','declined')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint loop_friend_request_not_self check (sender_id <> recipient_id),
  constraint loop_friend_request_pair_unique unique(sender_id, recipient_id)
);
create index if not exists loop_friend_requests_recipient_idx on public.friend_requests(recipient_id,status,created_at desc);
alter table public.friend_requests enable row level security;
grant select, insert, update, delete on public.friend_requests to authenticated;
drop policy if exists "Loop users read own friend requests" on public.friend_requests;
create policy "Loop users read own friend requests" on public.friend_requests for select to authenticated
  using (auth.uid() = sender_id or auth.uid() = recipient_id);
drop policy if exists "Loop users send friend requests" on public.friend_requests;
create policy "Loop users send friend requests" on public.friend_requests for insert to authenticated
  with check (auth.uid() = sender_id and status = 'pending');
drop policy if exists "Loop recipients respond to requests" on public.friend_requests;
create policy "Loop recipients respond to requests" on public.friend_requests for update to authenticated
  using (auth.uid() = recipient_id) with check (auth.uid() = recipient_id and status in ('accepted','declined'));
drop policy if exists "Loop users remove own requests" on public.friend_requests;
create policy "Loop users remove own requests" on public.friend_requests for delete to authenticated
  using ((auth.uid() = sender_id and status = 'pending') or (auth.uid() = sender_id and status = 'declined')
      or (auth.uid() = recipient_id and status = 'declined')
      or (status = 'accepted' and auth.uid() in (sender_id,recipient_id)));

-- ------------------------------------------------------------
-- Posts, photos/videos, likes, comments, bookmarks
-- ------------------------------------------------------------
create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references auth.users(id) on delete cascade,
  body text not null default '',
  media_url text,
  media_type text not null default 'text' check (media_type in ('text','image','video')),
  thumbnail_url text,
  visibility text not null default 'public' check (visibility in ('public','followers')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint loop_post_body_length check (char_length(body) <= 5000),
  constraint loop_post_has_content check (char_length(trim(body)) > 0 or media_url is not null)
);
create index if not exists loop_posts_created_idx on public.posts(created_at desc);
create index if not exists loop_posts_author_idx on public.posts(author_id,created_at desc);
alter table public.posts enable row level security;
grant select, insert, update, delete on public.posts to authenticated;
drop policy if exists "Loop public posts visible to signed-in users" on public.posts;
create policy "Loop public posts visible to signed-in users" on public.posts for select to authenticated
  using (visibility = 'public' or author_id = auth.uid() or exists (
    select 1 from public.follows f where f.follower_id = auth.uid() and f.following_id = author_id
  ));
drop policy if exists "Loop users create own posts" on public.posts;
create policy "Loop users create own posts" on public.posts for insert to authenticated
  with check (auth.uid() = author_id);
drop policy if exists "Loop authors update own posts" on public.posts;
create policy "Loop authors update own posts" on public.posts for update to authenticated
  using (auth.uid() = author_id) with check (auth.uid() = author_id);
drop policy if exists "Loop authors delete own posts" on public.posts;
create policy "Loop authors delete own posts" on public.posts for delete to authenticated
  using (auth.uid() = author_id);

create table if not exists public.post_likes (
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(post_id,user_id)
);
create index if not exists loop_post_likes_user_idx on public.post_likes(user_id,created_at desc);
alter table public.post_likes enable row level security;
grant select, insert, delete on public.post_likes to authenticated;
drop policy if exists "Loop likes visible to signed-in users" on public.post_likes;
create policy "Loop likes visible to signed-in users" on public.post_likes for select to authenticated using (true);
drop policy if exists "Loop users add own likes" on public.post_likes;
create policy "Loop users add own likes" on public.post_likes for insert to authenticated
  with check (auth.uid() = user_id);
drop policy if exists "Loop users remove own likes" on public.post_likes;
create policy "Loop users remove own likes" on public.post_likes for delete to authenticated
  using (auth.uid() = user_id);

create table if not exists public.post_comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists loop_post_comments_post_idx on public.post_comments(post_id,created_at);
alter table public.post_comments enable row level security;
grant select, insert, update, delete on public.post_comments to authenticated;
drop policy if exists "Loop comments visible with post" on public.post_comments;
create policy "Loop comments visible with post" on public.post_comments for select to authenticated
  using (exists(select 1 from public.posts p where p.id=post_id and
    (p.visibility='public' or p.author_id=auth.uid() or exists(select 1 from public.follows f where f.follower_id=auth.uid() and f.following_id=p.author_id))));
drop policy if exists "Loop users write own comments" on public.post_comments;
create policy "Loop users write own comments" on public.post_comments for insert to authenticated
  with check (auth.uid() = author_id and exists(select 1 from public.posts p where p.id=post_id));
drop policy if exists "Loop authors edit own comments" on public.post_comments;
create policy "Loop authors edit own comments" on public.post_comments for update to authenticated
  using (auth.uid()=author_id) with check (auth.uid()=author_id);
drop policy if exists "Loop authors delete own comments" on public.post_comments;
create policy "Loop authors delete own comments" on public.post_comments for delete to authenticated
  using (auth.uid()=author_id);

create table if not exists public.saved_posts (
  user_id uuid not null references auth.users(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(user_id,post_id)
);
alter table public.saved_posts enable row level security;
grant select, insert, delete on public.saved_posts to authenticated;
drop policy if exists "Loop users manage own saved posts" on public.saved_posts;
create policy "Loop users manage own saved posts" on public.saved_posts for all to authenticated
  using (auth.uid()=user_id) with check (auth.uid()=user_id);

-- ------------------------------------------------------------
-- Stories / ephemeral moments
-- ------------------------------------------------------------
create table if not exists public.stories (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references auth.users(id) on delete cascade,
  media_url text not null,
  media_type text not null default 'image' check (media_type in ('image','video')),
  caption text not null default '',
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '24 hours')
);
create index if not exists loop_stories_expiry_idx on public.stories(expires_at);
alter table public.stories enable row level security;
grant select, insert, delete on public.stories to authenticated;
drop policy if exists "Loop active stories visible to signed-in users" on public.stories;
create policy "Loop active stories visible to signed-in users" on public.stories for select to authenticated
  using (expires_at > now() and (author_id=auth.uid() or exists(select 1 from public.follows f where f.follower_id=auth.uid() and f.following_id=author_id)));
drop policy if exists "Loop users create own stories" on public.stories;
create policy "Loop users create own stories" on public.stories for insert to authenticated
  with check (auth.uid()=author_id);
drop policy if exists "Loop users delete own stories" on public.stories;
create policy "Loop users delete own stories" on public.stories for delete to authenticated
  using (auth.uid()=author_id);

create table if not exists public.story_views (
  story_id uuid not null references public.stories(id) on delete cascade,
  viewer_id uuid not null references auth.users(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  primary key(story_id,viewer_id)
);
alter table public.story_views enable row level security;
grant select, insert on public.story_views to authenticated;
drop policy if exists "Loop story authors and viewers read views" on public.story_views;
create policy "Loop story authors and viewers read views" on public.story_views for select to authenticated
  using (viewer_id=auth.uid() or exists(select 1 from public.stories s where s.id=story_id and s.author_id=auth.uid()));
drop policy if exists "Loop users record own story views" on public.story_views;
create policy "Loop users record own story views" on public.story_views for insert to authenticated
  with check (viewer_id=auth.uid());

-- ------------------------------------------------------------
-- Direct messages, friend-based private conversations and reactions
-- ------------------------------------------------------------
create table if not exists public.private_conversations (
  id uuid primary key default gen_random_uuid(),
  user_a uuid not null references auth.users(id) on delete cascade,
  user_b uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  last_message_at timestamptz not null default now(),
  constraint loop_conversation_distinct_users check (user_a <> user_b),
  constraint loop_conversation_sorted_pair check (user_a < user_b),
  constraint loop_conversation_unique_pair unique(user_a,user_b)
);
alter table public.private_conversations enable row level security;
grant select, insert, update on public.private_conversations to authenticated;
drop policy if exists "Loop participants view conversations" on public.private_conversations;
create policy "Loop participants view conversations" on public.private_conversations for select to authenticated
  using (auth.uid() in (user_a,user_b));
drop policy if exists "Loop friends create conversations" on public.private_conversations;
create policy "Loop friends create conversations" on public.private_conversations for insert to authenticated
  with check (auth.uid() in (user_a,user_b) and exists(
    select 1 from public.friend_requests fr where fr.status='accepted' and
    ((fr.sender_id=user_a and fr.recipient_id=user_b) or (fr.sender_id=user_b and fr.recipient_id=user_a))
  ));
drop policy if exists "Loop participants update conversations" on public.private_conversations;
create policy "Loop participants update conversations" on public.private_conversations for update to authenticated
  using (auth.uid() in (user_a,user_b)) with check (auth.uid() in (user_a,user_b));

create table if not exists public.dm_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.private_conversations(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  content text not null default '',
  attachment_url text,
  attachment_type text,
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  read_at timestamptz,
  constraint loop_dm_content_length check (char_length(content)<=4000),
  constraint loop_dm_has_content check (char_length(content)>0 or attachment_url is not null)
);
create index if not exists loop_dm_messages_conversation_idx on public.dm_messages(conversation_id,created_at);
alter table public.dm_messages enable row level security;
grant select, insert, update on public.dm_messages to authenticated;
drop policy if exists "Loop participants read DMs" on public.dm_messages;
create policy "Loop participants read DMs" on public.dm_messages for select to authenticated
  using (exists(select 1 from public.private_conversations c where c.id=conversation_id and auth.uid() in (c.user_a,c.user_b)));
drop policy if exists "Loop participants send own DMs" on public.dm_messages;
create policy "Loop participants send own DMs" on public.dm_messages for insert to authenticated
  with check (sender_id=auth.uid() and exists(select 1 from public.private_conversations c where c.id=conversation_id and auth.uid() in (c.user_a,c.user_b)));
drop policy if exists "Loop users edit own DMs" on public.dm_messages;
create policy "Loop users edit own DMs" on public.dm_messages for update to authenticated
  using (sender_id=auth.uid() and exists(select 1 from public.private_conversations c where c.id=conversation_id and auth.uid() in (c.user_a,c.user_b)))
  with check (sender_id=auth.uid());

create table if not exists public.dm_message_reactions (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.dm_messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  reaction text not null check (reaction in ('❤️','😂','👍','😮','😢','🔥')),
  created_at timestamptz not null default now(),
  constraint loop_dm_reaction_unique unique(message_id,user_id,reaction)
);
alter table public.dm_message_reactions enable row level security;
grant select, insert, delete on public.dm_message_reactions to authenticated;
drop policy if exists "Loop DM participants read reactions" on public.dm_message_reactions;
create policy "Loop DM participants read reactions" on public.dm_message_reactions for select to authenticated
  using (exists(select 1 from public.dm_messages m join public.private_conversations c on c.id=m.conversation_id where m.id=message_id and auth.uid() in (c.user_a,c.user_b)));
drop policy if exists "Loop users add own DM reactions" on public.dm_message_reactions;
create policy "Loop users add own DM reactions" on public.dm_message_reactions for insert to authenticated
  with check (user_id=auth.uid() and exists(select 1 from public.dm_messages m join public.private_conversations c on c.id=m.conversation_id where m.id=message_id and auth.uid() in (c.user_a,c.user_b)));
drop policy if exists "Loop users remove own DM reactions" on public.dm_message_reactions;
create policy "Loop users remove own DM reactions" on public.dm_message_reactions for delete to authenticated
  using (user_id=auth.uid());

-- ------------------------------------------------------------
-- In-app notifications and one-to-one voice/video call signalling
-- ------------------------------------------------------------
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references auth.users(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  type text not null check (type in ('like','comment','follow','friend_request','message','mention','system')),
  post_id uuid references public.posts(id) on delete cascade,
  comment_id uuid references public.post_comments(id) on delete cascade,
  message text not null default '',
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists loop_notifications_recipient_idx on public.notifications(recipient_id,created_at desc);
alter table public.notifications enable row level security;
grant select, update, delete on public.notifications to authenticated;
drop policy if exists "Loop users read own notifications" on public.notifications;
create policy "Loop users read own notifications" on public.notifications for select to authenticated using (recipient_id=auth.uid());
drop policy if exists "Loop users update own notifications" on public.notifications;
create policy "Loop users update own notifications" on public.notifications for update to authenticated using (recipient_id=auth.uid()) with check (recipient_id=auth.uid());
drop policy if exists "Loop users delete own notifications" on public.notifications;
create policy "Loop users delete own notifications" on public.notifications for delete to authenticated using (recipient_id=auth.uid());

create table if not exists public.call_sessions (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.private_conversations(id) on delete cascade,
  caller_id uuid not null references auth.users(id) on delete cascade,
  callee_id uuid not null references auth.users(id) on delete cascade,
  mode text not null default 'video' check (mode in ('voice','video')),
  status text not null default 'ringing' check (status in ('ringing','accepted','declined','missed','ended','cancelled')),
  created_at timestamptz not null default now(),
  accepted_at timestamptz,
  ended_at timestamptz,
  constraint loop_call_distinct_users check (caller_id<>callee_id)
);
create index if not exists loop_call_sessions_callee_idx on public.call_sessions(callee_id,status,created_at desc);
alter table public.call_sessions enable row level security;
grant select, insert, update on public.call_sessions to authenticated;
drop policy if exists "Loop call participants read sessions" on public.call_sessions;
create policy "Loop call participants read sessions" on public.call_sessions for select to authenticated using (auth.uid() in (caller_id,callee_id));
drop policy if exists "Loop conversation members start calls" on public.call_sessions;
create policy "Loop conversation members start calls" on public.call_sessions for insert to authenticated
  with check (caller_id=auth.uid() and exists(select 1 from public.private_conversations c where c.id=conversation_id and
    ((c.user_a=auth.uid() and c.user_b=callee_id) or (c.user_b=auth.uid() and c.user_a=callee_id))));
drop policy if exists "Loop call participants update sessions" on public.call_sessions;
create policy "Loop call participants update sessions" on public.call_sessions for update to authenticated
  using (auth.uid() in (caller_id,callee_id)) with check (auth.uid() in (caller_id,callee_id));

create table if not exists public.call_signals (
  id uuid primary key default gen_random_uuid(),
  call_id uuid not null references public.call_sessions(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  type text not null check (type in ('offer','answer','ice','hangup','reject')),
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint loop_signal_distinct_users check (sender_id<>recipient_id),
  constraint loop_signal_payload_object check (jsonb_typeof(payload)='object')
);
create index if not exists loop_call_signals_call_idx on public.call_signals(call_id,created_at);
alter table public.call_signals enable row level security;
grant select, insert on public.call_signals to authenticated;
drop policy if exists "Loop call participants read signals" on public.call_signals;
create policy "Loop call participants read signals" on public.call_signals for select to authenticated
  using (auth.uid() in (sender_id,recipient_id));
drop policy if exists "Loop call participants send signals" on public.call_signals;
create policy "Loop call participants send signals" on public.call_signals for insert to authenticated
  with check (sender_id=auth.uid() and exists(select 1 from public.call_sessions s where s.id=call_id and
    ((s.caller_id=auth.uid() and s.callee_id=recipient_id) or (s.callee_id=auth.uid() and s.caller_id=recipient_id))));

-- ------------------------------------------------------------
-- Storage buckets. Public post media is intentionally public;
-- private message attachments remain private to conversation members.
-- ------------------------------------------------------------
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('loop-public-media','loop-public-media',true,104857600,
  array['image/jpeg','image/png','image/webp','image/gif','image/avif','video/mp4','video/webm','video/quicktime'])
on conflict(id) do update set public=true,file_size_limit=104857600,
  allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists "Loop public media can be viewed" on storage.objects;
create policy "Loop public media can be viewed" on storage.objects for select
  using (bucket_id='loop-public-media');
drop policy if exists "Loop users upload to own media folder" on storage.objects;
create policy "Loop users upload to own media folder" on storage.objects for insert to authenticated
  with check (bucket_id='loop-public-media' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Loop users update own media" on storage.objects;
create policy "Loop users update own media" on storage.objects for update to authenticated
  using (bucket_id='loop-public-media' and (storage.foldername(name))[1]=auth.uid()::text)
  with check (bucket_id='loop-public-media' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Loop users delete own media" on storage.objects;
create policy "Loop users delete own media" on storage.objects for delete to authenticated
  using (bucket_id='loop-public-media' and (storage.foldername(name))[1]=auth.uid()::text);

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('loop-private-files','loop-private-files',false,15728640,
  array['image/jpeg','image/png','image/webp','application/pdf','text/plain'])
on conflict(id) do update set public=false,file_size_limit=15728640,
  allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists "Loop DM participants read private files" on storage.objects;
create policy "Loop DM participants read private files" on storage.objects for select to authenticated
  using (bucket_id='loop-private-files' and exists(
    select 1 from public.private_conversations c
    where c.id::text=(storage.foldername(name))[1] and auth.uid() in (c.user_a,c.user_b)));
drop policy if exists "Loop DM participants upload private files" on storage.objects;
create policy "Loop DM participants upload private files" on storage.objects for insert to authenticated
  with check (bucket_id='loop-private-files' and exists(
    select 1 from public.private_conversations c
    where c.id::text=(storage.foldername(name))[1] and auth.uid() in (c.user_a,c.user_b)));

-- Realtime: enable the listed tables manually in Database -> Publications -> supabase_realtime.
-- This script does not alter any existing McCrack Chat project or database.
