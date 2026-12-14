
-- Shared account profile extensions used by Loop.
-- These are additive columns on McCrack Chat's existing profiles table;
-- existing IDs, usernames, display names, status, and avatar data are preserved.
alter table public.profiles
  add column if not exists bio text not null default '',
  add column if not exists banner_url text;

-- McCrackLOOP COMPLETE DATABASE SETUP
-- Run this ONE file in the existing McCrack Chat Supabase project's SQL Editor.
--
-- Architecture:
--   Shared McCrack Chat systems reused without changing their existing behavior:
--     Supabase Auth, public.profiles (only bio/banner_url columns are added), existing friend relationships/requests,
--     existing conversations, messages (including dm_messages), and call system.
--   McCrackLOOP-only systems created here:
--     posts/feed, follows, likes, comments, saved posts, stories/story views,
--     notifications, clip likes/comments, and the loop-media storage bucket.
--
-- Safe to re-run: uses CREATE TABLE IF NOT EXISTS, ADD COLUMN IF NOT EXISTS,
-- and replaces only policies owned by this Loop setup.
-- This script only adds bio/banner_url columns to public.profiles; it does not alter existing Chat fields, rows, policies, or storage buckets.

-- McCrackLOOP tables for the EXISTING McCrack Chat Supabase project.
-- This script is additive: it does not alter or delete existing Chat fields or rows.
-- It adds only the Loop profile bio/banner columns; Auth settings, friend requests,
-- conversations, messages, and call tables remain unchanged.
-- Run once in the McCrack Chat project's Supabase SQL Editor.

create table if not exists public.loop_posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null default '',
  media_url text,
  media_type text not null default 'text' check (media_type in ('text','image','video')),
  thumbnail_url text,
  visibility text not null default 'public' check (visibility in ('public','followers')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint loop_posts_body_length check (char_length(body) <= 5000),
  constraint loop_posts_has_content check (char_length(trim(body)) > 0 or media_url is not null)
);
create index if not exists loop_posts_created_idx on public.loop_posts(created_at desc);
create index if not exists loop_posts_author_idx on public.loop_posts(author_id,created_at desc);
alter table public.loop_posts enable row level security;
grant select,insert,update,delete on public.loop_posts to authenticated;
create table if not exists public.loop_follows (
  follower_id uuid not null references public.profiles(id) on delete cascade,
  following_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(follower_id,following_id),
  constraint loop_follows_no_self check (follower_id<>following_id)
);
create index if not exists loop_follows_following_idx on public.loop_follows(following_id);
alter table public.loop_follows enable row level security;
grant select,insert,delete on public.loop_follows to authenticated;
drop policy if exists "Loop follows readable by signed in users" on public.loop_follows;
create policy "Loop follows readable by signed in users" on public.loop_follows for select to authenticated using (true);
drop policy if exists "Loop users follow as themselves" on public.loop_follows;
create policy "Loop users follow as themselves" on public.loop_follows for insert to authenticated with check (follower_id=auth.uid());
drop policy if exists "Loop users unfollow as themselves" on public.loop_follows;
create policy "Loop users unfollow as themselves" on public.loop_follows for delete to authenticated using (follower_id=auth.uid());


drop policy if exists "Loop posts readable by audience" on public.loop_posts;
create policy "Loop posts readable by audience" on public.loop_posts for select to authenticated
using (
  visibility='public' or author_id=auth.uid() or exists (
    select 1 from public.loop_follows f
    where f.follower_id=auth.uid() and f.following_id=author_id
  )
);
drop policy if exists "Loop users create own posts" on public.loop_posts;
create policy "Loop users create own posts" on public.loop_posts for insert to authenticated
with check (author_id=auth.uid());
drop policy if exists "Loop authors update own posts" on public.loop_posts;
create policy "Loop authors update own posts" on public.loop_posts for update to authenticated
using (author_id=auth.uid()) with check (author_id=auth.uid());
drop policy if exists "Loop authors delete own posts" on public.loop_posts;
create policy "Loop authors delete own posts" on public.loop_posts for delete to authenticated
using (author_id=auth.uid());

create table if not exists public.loop_post_likes (
  post_id uuid not null references public.loop_posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(post_id,user_id)
);
create index if not exists loop_post_likes_user_idx on public.loop_post_likes(user_id,created_at desc);
alter table public.loop_post_likes enable row level security;
grant select,insert,delete on public.loop_post_likes to authenticated;
drop policy if exists "Loop likes readable by signed in users" on public.loop_post_likes;
create policy "Loop likes readable by signed in users" on public.loop_post_likes for select to authenticated using (true);
drop policy if exists "Loop users like as themselves" on public.loop_post_likes;
create policy "Loop users like as themselves" on public.loop_post_likes for insert to authenticated
with check (user_id=auth.uid() and exists (select 1 from public.loop_posts p where p.id=post_id));
drop policy if exists "Loop users remove own likes" on public.loop_post_likes;
create policy "Loop users remove own likes" on public.loop_post_likes for delete to authenticated using (user_id=auth.uid());

create table if not exists public.loop_post_comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.loop_posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists loop_post_comments_post_idx on public.loop_post_comments(post_id,created_at);
alter table public.loop_post_comments enable row level security;
grant select,insert,delete on public.loop_post_comments to authenticated;
drop policy if exists "Loop comments readable with post" on public.loop_post_comments;
create policy "Loop comments readable with post" on public.loop_post_comments for select to authenticated
using (exists (select 1 from public.loop_posts p where p.id=post_id));
drop policy if exists "Loop users create own comments" on public.loop_post_comments;
create policy "Loop users create own comments" on public.loop_post_comments for insert to authenticated
with check (author_id=auth.uid() and exists (select 1 from public.loop_posts p where p.id=post_id));
drop policy if exists "Loop users delete own comments" on public.loop_post_comments;
create policy "Loop users delete own comments" on public.loop_post_comments for delete to authenticated
using (author_id=auth.uid() or exists (select 1 from public.loop_posts p where p.id=post_id and p.author_id=auth.uid()));

create table if not exists public.loop_saved_posts (
  user_id uuid not null references public.profiles(id) on delete cascade,
  post_id uuid not null references public.loop_posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(user_id,post_id)
);
alter table public.loop_saved_posts enable row level security;
grant select,insert,delete on public.loop_saved_posts to authenticated;
drop policy if exists "Loop users manage own saved posts" on public.loop_saved_posts;
create policy "Loop users manage own saved posts" on public.loop_saved_posts for all to authenticated
using (user_id=auth.uid()) with check (user_id=auth.uid());

create table if not exists public.loop_stories (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  media_url text not null,
  media_type text not null check (media_type in ('image','video')),
  caption text not null default '',
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now()+interval '24 hours')
);
create index if not exists loop_stories_expiry_idx on public.loop_stories(expires_at desc);
alter table public.loop_stories enable row level security;
grant select,insert,delete on public.loop_stories to authenticated;
drop policy if exists "Loop active stories readable" on public.loop_stories;
create policy "Loop active stories readable" on public.loop_stories for select to authenticated using (expires_at>now());
drop policy if exists "Loop users create own stories" on public.loop_stories;
create policy "Loop users create own stories" on public.loop_stories for insert to authenticated with check (author_id=auth.uid());
drop policy if exists "Loop users delete own stories" on public.loop_stories;
create policy "Loop users delete own stories" on public.loop_stories for delete to authenticated using (author_id=auth.uid());

create table if not exists public.loop_story_views (
  story_id uuid not null references public.loop_stories(id) on delete cascade,
  viewer_id uuid not null references public.profiles(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  primary key(story_id,viewer_id)
);
alter table public.loop_story_views enable row level security;
grant select,insert on public.loop_story_views to authenticated;
drop policy if exists "Loop story owners and viewers read views" on public.loop_story_views;
create policy "Loop story owners and viewers read views" on public.loop_story_views for select to authenticated
using (viewer_id=auth.uid() or exists (select 1 from public.loop_stories s where s.id=story_id and s.author_id=auth.uid()));
drop policy if exists "Loop users record own story views" on public.loop_story_views;
create policy "Loop users record own story views" on public.loop_story_views for insert to authenticated
with check (viewer_id=auth.uid());

create table if not exists public.loop_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  actor_id uuid references public.profiles(id) on delete set null,
  kind text not null check (kind in ('like','comment','follow','mention','story_reply')),
  post_id uuid references public.loop_posts(id) on delete cascade,
  comment_id uuid references public.loop_post_comments(id) on delete cascade,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists loop_notifications_recipient_idx on public.loop_notifications(recipient_id,created_at desc);
alter table public.loop_notifications enable row level security;
grant select,update on public.loop_notifications to authenticated;
drop policy if exists "Loop users read own notifications" on public.loop_notifications;
create policy "Loop users read own notifications" on public.loop_notifications for select to authenticated using (recipient_id=auth.uid());
drop policy if exists "Loop users update own notifications" on public.loop_notifications;
create policy "Loop users update own notifications" on public.loop_notifications for update to authenticated
using (recipient_id=auth.uid()) with check (recipient_id=auth.uid());

-- Separate media bucket; existing McCrack Chat storage buckets and policies are untouched.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('loop-media','loop-media',true,104857600,
  array['image/jpeg','image/png','image/webp','image/gif','image/avif','video/mp4','video/webm','video/quicktime'])
on conflict (id) do nothing;
drop policy if exists "Loop media is publicly readable" on storage.objects;
create policy "Loop media is publicly readable" on storage.objects for select
using (bucket_id='loop-media');
drop policy if exists "Loop users upload own Loop media" on storage.objects;
create policy "Loop users upload own Loop media" on storage.objects for insert to authenticated
with check (bucket_id='loop-media' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Loop users update own Loop media" on storage.objects;
create policy "Loop users update own Loop media" on storage.objects for update to authenticated
using (bucket_id='loop-media' and (storage.foldername(name))[1]=auth.uid()::text)
with check (bucket_id='loop-media' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Loop users delete own Loop media" on storage.objects;
create policy "Loop users delete own Loop media" on storage.objects for delete to authenticated
using (bucket_id='loop-media' and (storage.foldername(name))[1]=auth.uid()::text);

-- Realtime can be enabled later in Database -> Publications if desired.
-- This setup reuses McCrack Chat's existing Auth and public.profiles table.

 
-- STORY CUSTOMIZATION FIELDS
alter table public.loop_stories
  add column if not exists text_color text not null default '#ffffff',
  add column if not exists background_theme text not null default 'ocean';

-- LOOP CLIPS: clips are video posts in public.loop_posts. These tables store
-- clip-specific reactions/comments without duplicating posts or Chat messages.
create table if not exists public.loop_clip_likes (
  clip_id uuid not null references public.loop_posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (clip_id,user_id)
);
create index if not exists loop_clip_likes_user_idx
  on public.loop_clip_likes(user_id,created_at desc);
alter table public.loop_clip_likes enable row level security;
grant select,insert,delete on public.loop_clip_likes to authenticated;
drop policy if exists "Loop clip likes readable" on public.loop_clip_likes;
create policy "Loop clip likes readable" on public.loop_clip_likes
  for select to authenticated using (true);
drop policy if exists "Loop users like clips as themselves" on public.loop_clip_likes;
create policy "Loop users like clips as themselves" on public.loop_clip_likes
  for insert to authenticated with check (
    user_id=auth.uid() and exists (
      select 1 from public.loop_posts p
      where p.id=clip_id and p.media_type='video'
    )
  );
drop policy if exists "Loop users unlike clips" on public.loop_clip_likes;
create policy "Loop users unlike clips" on public.loop_clip_likes
  for delete to authenticated using (user_id=auth.uid());

create table if not exists public.loop_clip_comments (
  id uuid primary key default gen_random_uuid(),
  clip_id uuid not null references public.loop_posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists loop_clip_comments_clip_idx
  on public.loop_clip_comments(clip_id,created_at);
alter table public.loop_clip_comments enable row level security;
grant select,insert,delete on public.loop_clip_comments to authenticated;
drop policy if exists "Loop clip comments readable" on public.loop_clip_comments;
create policy "Loop clip comments readable" on public.loop_clip_comments
  for select to authenticated using (
    exists (select 1 from public.loop_posts p where p.id=clip_id and p.media_type='video')
  );
drop policy if exists "Loop users comment on clips" on public.loop_clip_comments;
create policy "Loop users comment on clips" on public.loop_clip_comments
  for insert to authenticated with check (
    author_id=auth.uid() and exists (
      select 1 from public.loop_posts p
      where p.id=clip_id and p.media_type='video'
    )
  );
drop policy if exists "Loop users delete own clip comments" on public.loop_clip_comments;
create policy "Loop users delete own clip comments" on public.loop_clip_comments
  for delete to authenticated using (author_id=auth.uid());

-- Realtime is optional. Enable the relevant loop_* tables in
-- Database -> Publications only if the app later uses realtime subscriptions.



-- ============================================================
-- ADDITIONAL WORKING-FEATURE SUPPORT
-- These additions are Loop-only. No McCrack Chat tables are altered.
-- ============================================================

-- Story replies let viewers reply to a story without using the Chat DM schema.
create table if not exists public.loop_story_replies (
  id uuid primary key default gen_random_uuid(),
  story_id uuid not null references public.loop_stories(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index if not exists loop_story_replies_story_idx
  on public.loop_story_replies(story_id,created_at);
alter table public.loop_story_replies enable row level security;
grant select,insert,delete on public.loop_story_replies to authenticated;
drop policy if exists "Loop active story replies readable" on public.loop_story_replies;
create policy "Loop active story replies readable" on public.loop_story_replies
  for select to authenticated using (
    exists (select 1 from public.loop_stories s
      where s.id=story_id and s.expires_at>now())
  );
drop policy if exists "Loop users reply as themselves" on public.loop_story_replies;
create policy "Loop users reply as themselves" on public.loop_story_replies
  for insert to authenticated with check (
    author_id=auth.uid() and exists (
      select 1 from public.loop_stories s
      where s.id=story_id and s.expires_at>now() and s.author_id<>auth.uid()
    )
  );
drop policy if exists "Loop users delete own story replies" on public.loop_story_replies;
create policy "Loop users delete own story replies" on public.loop_story_replies
  for delete to authenticated using (author_id=auth.uid());

-- Track post/clip views so view counts can be real rather than hard-coded.
create table if not exists public.loop_post_views (
  post_id uuid not null references public.loop_posts(id) on delete cascade,
  viewer_id uuid not null references public.profiles(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  primary key(post_id,viewer_id)
);
create index if not exists loop_post_views_viewer_idx
  on public.loop_post_views(viewer_id,viewed_at desc);
alter table public.loop_post_views enable row level security;
grant select,insert on public.loop_post_views to authenticated;
drop policy if exists "Loop users read post view counts" on public.loop_post_views;
create policy "Loop users read post view counts" on public.loop_post_views
  for select to authenticated using (
    viewer_id=auth.uid() or exists (
      select 1 from public.loop_posts p
      where p.id=post_id and p.author_id=auth.uid()
    )
  );
drop policy if exists "Loop users record own post views" on public.loop_post_views;
create policy "Loop users record own post views" on public.loop_post_views
  for insert to authenticated with check (
    viewer_id=auth.uid() and exists (
      select 1 from public.loop_posts p where p.id=post_id
    )
  );

-- Link notifications back to the Loop content that caused them.
alter table public.loop_notifications
  add column if not exists story_id uuid references public.loop_stories(id) on delete cascade,
  add column if not exists clip_comment_id uuid references public.loop_clip_comments(id) on delete cascade;

-- Notifications are generated by database triggers. The browser client does
-- not receive permission to insert arbitrary notifications.
create or replace function public.loop_notify_post_like()
returns trigger language plpgsql security definer
set search_path=public
as $$
declare target uuid;
begin
  select author_id into target from public.loop_posts where id=new.post_id;
  if target is not null and target<>new.user_id then
    insert into public.loop_notifications(recipient_id,actor_id,kind,post_id)
    values(target,new.user_id,'like',new.post_id);
  end if;
  return new;
end;
$$;

create or replace function public.loop_notify_post_comment()
returns trigger language plpgsql security definer
set search_path=public
as $$
declare target uuid;
begin
  select author_id into target from public.loop_posts where id=new.post_id;
  if target is not null and target<>new.author_id then
    insert into public.loop_notifications(recipient_id,actor_id,kind,post_id,comment_id)
    values(target,new.author_id,'comment',new.post_id,new.id);
  end if;
  return new;
end;
$$;

create or replace function public.loop_notify_follow()
returns trigger language plpgsql security definer
set search_path=public
as $$
begin
  if new.following_id<>new.follower_id then
    insert into public.loop_notifications(recipient_id,actor_id,kind)
    values(new.following_id,new.follower_id,'follow');
  end if;
  return new;
end;
$$;

create or replace function public.loop_notify_clip_like()
returns trigger language plpgsql security definer
set search_path=public
as $$
declare target uuid;
begin
  select author_id into target from public.loop_posts where id=new.clip_id;
  if target is not null and target<>new.user_id then
    insert into public.loop_notifications(recipient_id,actor_id,kind,post_id)
    values(target,new.user_id,'like',new.clip_id);
  end if;
  return new;
end;
$$;

create or replace function public.loop_notify_clip_comment()
returns trigger language plpgsql security definer
set search_path=public
as $$
declare target uuid;
begin
  select author_id into target from public.loop_posts where id=new.clip_id;
  if target is not null and target<>new.author_id then
    insert into public.loop_notifications(recipient_id,actor_id,kind,post_id,clip_comment_id)
    values(target,new.author_id,'comment',new.clip_id,new.id);
  end if;
  return new;
end;
$$;

create or replace function public.loop_notify_story_reply()
returns trigger language plpgsql security definer
set search_path=public
as $$
declare target uuid;
begin
  select author_id into target from public.loop_stories where id=new.story_id;
  if target is not null and target<>new.author_id then
    insert into public.loop_notifications(recipient_id,actor_id,kind,story_id)
    values(target,new.author_id,'story_reply',new.story_id);
  end if;
  return new;
end;
$$;

drop trigger if exists loop_post_like_notification on public.loop_post_likes;
create trigger loop_post_like_notification after insert on public.loop_post_likes
for each row execute function public.loop_notify_post_like();

drop trigger if exists loop_post_comment_notification on public.loop_post_comments;
create trigger loop_post_comment_notification after insert on public.loop_post_comments
for each row execute function public.loop_notify_post_comment();

drop trigger if exists loop_follow_notification on public.loop_follows;
create trigger loop_follow_notification after insert on public.loop_follows
for each row execute function public.loop_notify_follow();

drop trigger if exists loop_clip_like_notification on public.loop_clip_likes;
create trigger loop_clip_like_notification after insert on public.loop_clip_likes
for each row execute function public.loop_notify_clip_like();

drop trigger if exists loop_clip_comment_notification on public.loop_clip_comments;
create trigger loop_clip_comment_notification after insert on public.loop_clip_comments
for each row execute function public.loop_notify_clip_comment();

drop trigger if exists loop_story_reply_notification on public.loop_story_replies;
create trigger loop_story_reply_notification after insert on public.loop_story_replies
for each row execute function public.loop_notify_story_reply();

-- Ensure trigger functions cannot be called directly by normal clients.
revoke all on function public.loop_notify_post_like() from public, anon, authenticated;
revoke all on function public.loop_notify_post_comment() from public, anon, authenticated;
revoke all on function public.loop_notify_follow() from public, anon, authenticated;
revoke all on function public.loop_notify_clip_like() from public, anon, authenticated;
revoke all on function public.loop_notify_clip_comment() from public, anon, authenticated;
revoke all on function public.loop_notify_story_reply() from public, anon, authenticated;

-- Allow users to read their own notification list and mark it read.
-- Existing notification RLS policies remain the authority for row ownership.
grant select,update on public.loop_notifications to authenticated;

-- Optional cleanup helper for expired stories. It only deletes Loop stories.
create or replace function public.loop_delete_expired_stories()
returns integer language plpgsql security definer
set search_path=public
as $$
declare removed integer;
begin
  delete from public.loop_stories where expires_at<=now();
  get diagnostics removed = row_count;
  return removed;
end;
$$;
revoke all on function public.loop_delete_expired_stories() from public, anon, authenticated;

-- NOTE: The shared Chat profile, friend, message, conversation, and call tables
-- intentionally receive no DDL here. Profile edits use existing profile fields;
-- Chat functions continue to use the existing McCrack Chat implementation.



-- STORY REACTIONS (Loop-only; does not modify McCrack Chat tables).
create table if not exists public.loop_story_reactions (
  story_id uuid not null references public.loop_stories(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  reaction text not null check (char_length(trim(reaction)) between 1 and 12),
  created_at timestamptz not null default now(),
  primary key (story_id,user_id,reaction)
);
create index if not exists loop_story_reactions_story_idx
  on public.loop_story_reactions(story_id,created_at desc);
alter table public.loop_story_reactions enable row level security;
grant select,insert,delete on public.loop_story_reactions to authenticated;
drop policy if exists "Loop active story reactions readable" on public.loop_story_reactions;
create policy "Loop active story reactions readable" on public.loop_story_reactions
  for select to authenticated using (
    exists (select 1 from public.loop_stories s
      where s.id=story_id and s.expires_at>now())
  );
drop policy if exists "Loop users react as themselves" on public.loop_story_reactions;
create policy "Loop users react as themselves" on public.loop_story_reactions
  for insert to authenticated with check (
    user_id=auth.uid() and exists (select 1 from public.loop_stories s
      where s.id=story_id and s.expires_at>now() and s.author_id<>auth.uid())
  );
drop policy if exists "Loop users remove own story reactions" on public.loop_story_reactions;
create policy "Loop users remove own story reactions" on public.loop_story_reactions
  for delete to authenticated using (user_id=auth.uid());

-- STORY TEXT POSITION + STORY POLICY FIXES (safe to rerun)
alter table public.loop_stories
  add column if not exists text_x numeric not null default 50,
  add column if not exists text_y numeric not null default 50;

-- Replies/reactions are allowed on every active story; ownership is still enforced.
drop policy if exists "Loop users reply as themselves" on public.loop_story_replies;
create policy "Loop users reply as themselves" on public.loop_story_replies
  for insert to authenticated with check (
    author_id=auth.uid() and exists (
      select 1 from public.loop_stories s where s.id=story_id and s.expires_at>now()
    )
  );

drop policy if exists "Loop users react as themselves" on public.loop_story_reactions;
create policy "Loop users react as themselves" on public.loop_story_reactions
  for insert to authenticated with check (
    user_id=auth.uid() and exists (
      select 1 from public.loop_stories s where s.id=story_id and s.expires_at>now()
    )
  );

-- Story-view upserts need update permission for the viewer's own row.
grant update on public.loop_story_views to authenticated;
drop policy if exists "Loop users update own story views" on public.loop_story_views;
create policy "Loop users update own story views" on public.loop_story_views
  for update to authenticated using (viewer_id=auth.uid()) with check (viewer_id=auth.uid());

-- POST REACTIONS (emoji reactions, separate from the Like button).
create table if not exists public.loop_post_reactions (
  post_id uuid not null references public.loop_posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  reaction text not null check (char_length(trim(reaction)) between 1 and 12),
  created_at timestamptz not null default now(),
  primary key(post_id,user_id)
);
alter table public.loop_post_reactions enable row level security;
grant select,insert,update,delete on public.loop_post_reactions to authenticated;
drop policy if exists "Loop post reactions readable" on public.loop_post_reactions;
create policy "Loop post reactions readable" on public.loop_post_reactions
  for select to authenticated using (true);
drop policy if exists "Loop users react to posts as themselves" on public.loop_post_reactions;
create policy "Loop users react to posts as themselves" on public.loop_post_reactions
  for insert to authenticated with check (
    user_id=auth.uid() and exists(select 1 from public.loop_posts p where p.id=post_id)
  );
drop policy if exists "Loop users update own post reactions" on public.loop_post_reactions;
create policy "Loop users update own post reactions" on public.loop_post_reactions
  for update to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
drop policy if exists "Loop users remove own post reactions" on public.loop_post_reactions;
create policy "Loop users remove own post reactions" on public.loop_post_reactions
  for delete to authenticated using (user_id=auth.uid());
