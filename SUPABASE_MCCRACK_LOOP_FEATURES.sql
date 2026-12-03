-- McCrackLOOP feature expansion (additive)
-- Run this in the EXISTING McCrack Chat Supabase project.
-- Does not alter McCrack Chat profiles, auth, dm_messages, conversations, or storage.

-- Profile-follow and social features are already created by the base setup.
-- Extend stories with the user's chosen overlay style.
alter table public.loop_stories
  add column if not exists text_color text not null default '#ffffff',
  add column if not exists background_theme text not null default 'ocean';

-- Messaging, calls, friends, friend requests, and profiles are shared with
-- the existing McCrack Chat backend. Do not create duplicate Loop tables for them.

-- Reactions for short-form Loop Clips. Clips themselves are video posts in loop_posts.
create table if not exists public.loop_clip_likes (
  clip_id uuid not null references public.loop_posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (clip_id,user_id)
);
create table if not exists public.loop_clip_comments (
  id uuid primary key default gen_random_uuid(),
  clip_id uuid not null references public.loop_posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
alter table public.loop_clip_likes enable row level security;
alter table public.loop_clip_comments enable row level security;
grant select,insert,delete on public.loop_clip_likes to authenticated;
grant select,insert,delete on public.loop_clip_comments to authenticated;
drop policy if exists "Loop clip likes readable" on public.loop_clip_likes;
create policy "Loop clip likes readable" on public.loop_clip_likes for select to authenticated using (true);
drop policy if exists "Loop users like clips as themselves" on public.loop_clip_likes;
create policy "Loop users like clips as themselves" on public.loop_clip_likes
for insert to authenticated with check (user_id=auth.uid());
drop policy if exists "Loop users unlike clips" on public.loop_clip_likes;
create policy "Loop users unlike clips" on public.loop_clip_likes
for delete to authenticated using (user_id=auth.uid());
drop policy if exists "Loop clip comments readable" on public.loop_clip_comments;
create policy "Loop clip comments readable" on public.loop_clip_comments for select to authenticated using (true);
drop policy if exists "Loop users comment on clips" on public.loop_clip_comments;
create policy "Loop users comment on clips" on public.loop_clip_comments
for insert to authenticated with check (author_id=auth.uid());
drop policy if exists "Loop users delete own clip comments" on public.loop_clip_comments;
create policy "Loop users delete own clip comments" on public.loop_clip_comments
for delete to authenticated using (author_id=auth.uid());

-- Keep public story media in the existing Loop-only bucket. No Chat buckets are changed.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('loop-media','loop-media',true,104857600,
  array['image/jpeg','image/png','image/webp','image/gif','image/avif','video/mp4','video/webm','video/quicktime'])
on conflict (id) do nothing;

-- Notifications can be inserted only by trusted database triggers or service-side code;
-- clients can only read/update their own notifications.
