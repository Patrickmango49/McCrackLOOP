# McCrack Loop

McCrack Loop is a standalone social app developed in its own repository. It shares the existing McCrack Chat Supabase project for account sign-in and profile identity, while keeping Loop-specific social data in separate `loop_*` tables.

## Current interface
- Responsive dark charcoal/cyan liquid-glass layout.
- Home feed, Explore, vertical Loop Clips, profile, messages, notifications, and post composer.
- McCrack Chat email/password accounts are used for Loop sign-in.
- Loop text posts, likes, and comments are connected directly to Supabase.
- The media bucket and additional Loop tables are prepared by the SQL setup; some UI areas such as story creation, follows, saved posts, and Loop-specific notifications still need their interface wiring.

## Backend: use the existing McCrack Chat project

**Do not create another Supabase project for Loop.** The frontend connects directly to the existing McCrack Chat Supabase project and uses the same Auth session. It reuses the existing `public.profiles` table for account identity.

To add Loop's database objects safely:

1. Open the existing McCrack Chat project in the Supabase Dashboard.
2. Open **SQL Editor** and create a new query.
3. Copy and run the complete [SUPABASE_MCCRACK_CHAT_BACKEND_SETUP.sql](./SUPABASE_MCCRACK_CHAT_BACKEND_SETUP.sql) file.
4. Return to [McCrackLOOP](https://patrickmango49.github.io/McCrackLOOP/) and sign in with the same McCrack Chat account.

The SQL is designed to be additive. It creates Loop-only tables named `loop_posts`, `loop_follows`, `loop_post_likes`, `loop_post_comments`, `loop_saved_posts`, `loop_stories`, `loop_story_views`, and `loop_notifications`, plus a separate `loop-media` storage bucket. It does not alter or delete McCrack Chat's existing tables, Auth users, profiles, friend requests, conversations, messages, or storage buckets.

Loop uses the existing Chat `profiles` table for shared identity and can use the existing Chat friend and DM tables for shared messaging. No service-role or secret key is used in browser code.

## Repository boundary

All McCrackLOOP frontend and Loop-specific SQL changes belong in this repository. McCrack Chat and McCrackOS repositories are not modified by this setup.
