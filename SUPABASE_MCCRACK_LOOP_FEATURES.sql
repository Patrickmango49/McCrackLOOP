-- McCrackLOOP feature expansion (additive)
-- Run this in the EXISTING McCrack Chat Supabase project.
-- Does not alter McCrack Chat profiles, auth, dm_messages, conversations, or storage.

-- Profile-follow and social features are already created by the base setup.
-- Extend stories with the user's chosen overlay style.
alter table public.loop_stories
  add column if not exists text_color text not null default '#ffffff',
  add column if not exists background_theme text not null default 'ocean';

-- Direct messages are Loop-specific tables in the shared Chat project.
create table if not exists public.loop_conversations (
  id uuid primary key default gen_random_uuid(),
  created_by uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.loop_conversation_members (
  conversation_id uuid not null references public.loop_conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  joined_at timestamptz not null default now(),
  last_read_at timestamptz,
  primary key (conversation_id,user_id)
);
create table if not exists public.loop_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.loop_conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 5000),
  created_at timestamptz not null default now(),
  edited_at timestamptz
);
create index if not exists loop_messages_conversation_idx
  on public.loop_messages(conversation_id,created_at);
create index if not exists loop_members_user_idx
  on public.loop_conversation_members(user_id,joined_at desc);

create or replace function public.loop_is_conversation_member(check_conversation uuid, check_user uuid default auth.uid())
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.loop_conversation_members m
    where m.conversation_id=check_conversation and m.user_id=check_user
  );
$$;
revoke all on function public.loop_is_conversation_member(uuid,uuid) from public;
grant execute on function public.loop_is_conversation_member(uuid,uuid) to authenticated;

alter table public.loop_conversations enable row level security;
alter table public.loop_conversation_members enable row level security;
alter table public.loop_messages enable row level security;
grant select,insert,update on public.loop_conversations to authenticated;
grant select,insert,update,delete on public.loop_conversation_members to authenticated;
grant select,insert,update,delete on public.loop_messages to authenticated;

drop policy if exists "Loop members read their conversations" on public.loop_conversations;
create policy "Loop members read their conversations" on public.loop_conversations
for select to authenticated using (public.loop_is_conversation_member(id));
drop policy if exists "Loop users create conversations" on public.loop_conversations;
create policy "Loop users create conversations" on public.loop_conversations
for insert to authenticated with check (created_by=auth.uid());
drop policy if exists "Loop members update conversations" on public.loop_conversations;
create policy "Loop members update conversations" on public.loop_conversations
for update to authenticated using (public.loop_is_conversation_member(id))
with check (public.loop_is_conversation_member(id));

drop policy if exists "Loop members read membership" on public.loop_conversation_members;
create policy "Loop members read membership" on public.loop_conversation_members
for select to authenticated using (public.loop_is_conversation_member(conversation_id));
drop policy if exists "Loop users join conversations they create" on public.loop_conversation_members;
create policy "Loop users join conversations they create" on public.loop_conversation_members
for insert to authenticated with check (
  user_id=auth.uid() or exists (
    select 1 from public.loop_conversations c
    where c.id=conversation_id and c.created_by=auth.uid()
  )
);
drop policy if exists "Loop users update own membership" on public.loop_conversation_members;
create policy "Loop users update own membership" on public.loop_conversation_members
for update to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
drop policy if exists "Loop users leave conversations" on public.loop_conversation_members;
create policy "Loop users leave conversations" on public.loop_conversation_members
for delete to authenticated using (user_id=auth.uid());

drop policy if exists "Loop members read messages" on public.loop_messages;
create policy "Loop members read messages" on public.loop_messages
for select to authenticated using (public.loop_is_conversation_member(conversation_id));
drop policy if exists "Loop members send messages as themselves" on public.loop_messages;
create policy "Loop members send messages as themselves" on public.loop_messages
for insert to authenticated with check (
  sender_id=auth.uid() and public.loop_is_conversation_member(conversation_id)
);
drop policy if exists "Loop senders edit own messages" on public.loop_messages;
create policy "Loop senders edit own messages" on public.loop_messages
for update to authenticated using (sender_id=auth.uid() and public.loop_is_conversation_member(conversation_id))
with check (sender_id=auth.uid() and public.loop_is_conversation_member(conversation_id));
drop policy if exists "Loop senders delete own messages" on public.loop_messages;
create policy "Loop senders delete own messages" on public.loop_messages
for delete to authenticated using (sender_id=auth.uid());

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
