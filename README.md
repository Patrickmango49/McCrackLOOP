# McCrack Loop

McCrack Loop is a standalone social app developed in its own repository. It shares the existing McCrack Chat Supabase project for account sign-in and profile identity, while keeping Loop-specific social data in separate `loop_*` tables.

## Current interface
- Responsive dark/cyan interface with a full-width desktop inbox and mobile layouts.
- Home feed, Explore account search, vertical Loop Clips, full member profile pages, notifications, and media/text post creation.
- Shared McCrack Chat sign-in and the existing shared profile row for username, display name, avatar, bio, and banner.
- Persistent post likes, emoji reactions, comments, saved posts, follows, stories, story reactions/replies, and notifications.
- Draggable story text is saved with its position and appears over the story media.
- Private messages reuse McCrack Chat's existing conversations and messages. Voice/video calls load the same call engine and reuse the existing call_sessions and call_signals tables from McCrack Chat.

## Backend: use the existing McCrack Chat project

**Do not create another Supabase project for Loop.** The frontend connects directly to the existing McCrack Chat Supabase project and uses the same Auth session. It reuses the existing `public.profiles` table for account identity.

To install or update Loop's database objects safely:

1. Open the existing McCrack Chat project in the Supabase Dashboard.
2. Open **SQL Editor** and create a new query.
3. Copy and run the complete [SUPABASE_MCCRACKLOOP_ALL_FEATURES_SETUP.sql](./SUPABASE_MCCRACKLOOP_ALL_FEATURES_SETUP.sql) file. It is additive and safe to rerun; it adds the Loop tables, shared profile bio/banner fields, story text-position fields, and the Loop media bucket/policies.
4. If voice/video calls are not already enabled in McCrack Chat, run the original Chat project's [SUPABASE_CALLS_SETUP.sql](https://github.com/Patrickmango49/McCrack-Chat/blob/main/SUPABASE_CALLS_SETUP.sql) once. Loop does not recreate or modify those call tables.
5. Return to [McCrackLOOP](https://patrickmango49.github.io/McCrackLOOP/) and sign in with the same McCrack Chat account.

The SQL is designed to be additive. It creates Loop-only tables for posts, follows, likes, emoji reactions, comments, saved posts, stories, story views/reactions/replies, clips, post views, and notifications, plus a separate `loop-media` storage bucket. On the shared `public.profiles` table it only adds the `bio` and `banner_url` columns needed for profile editing; it preserves existing rows and all existing Chat fields. It does not modify or delete Auth users, friend requests, conversations, messages, existing Chat storage buckets, or the Chat call tables.

Loop uses the existing Chat `profiles` table for shared identity and can use the existing Chat friend and DM tables for shared messaging. No service-role or secret key is used in browser code.

## Repository boundary

All McCrackLOOP frontend and Loop-specific SQL changes belong in this repository. McCrack Chat and McCrackOS repositories are not modified by this setup.
