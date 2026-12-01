# McCrack Loop

McCrack Loop is a standalone social app combining a creator-first feed, vertical short videos, profiles, stories, and private messaging. It is developed separately from McCrack Chat and McCrackOS.

## Current UI
- Responsive desktop and mobile interface with a charcoal/cyan visual system.
- A dedicated **Loop** vertical video stream with scroll snapping, automatic play/pause as clips enter/leave view, mute controls, likes, and share actions.
- A simpler home feed; the Instagram-style story rail has been removed from the main layout.
- Explore gallery, profile, messages, notifications, and post composer screens.
- Demo content is still used in the UI; user-generated content is not yet connected to Supabase.

## Supabase backend

**Use a brand-new Supabase project dedicated to McCrack Loop. Do not run the Loop SQL in the existing McCrack Chat project.**

The file [SUPABASE_LOOP_SETUP.sql](./SUPABASE_LOOP_SETUP.sql) creates Loop's own schema and storage buckets, including:
- Supabase Auth profile records and user preferences
- Follows and friend requests
- Posts with image/video metadata, likes, comments, and saved posts
- 24-hour stories and story views
- Private conversations, DMs, and message reactions
- In-app notifications
- One-to-one voice/video call session and signalling tables
- Public post-media and private DM-attachment storage buckets
- Row-level security policies for user-owned and participant-only data

### Setup
1. Create a separate project at https://supabase.com/dashboard.
2. In that new project's **SQL Editor**, run the entire `SUPABASE_LOOP_SETUP.sql` file.
3. In **Authentication → URL Configuration**, add the deployed McCrack Loop URL as the Site URL and an allowed redirect URL.
4. In **Database → Publications → supabase_realtime**, enable the tables listed at the end of the SQL file.
5. Copy the project's **Project URL** and **anon/publishable key** for the next frontend integration step.

The frontend is **not connected to Supabase yet**. The SQL schema is prepared, but the project URL/key are not configured and auth, feed, uploads, messaging, and realtime calls still need to be wired into the app. Never put a Supabase `service_role` or secret key in browser code.

### Account separation
A separate Supabase project keeps McCrack Loop's tables, policies, storage, and auth configuration isolated from McCrack Chat. Accounts in the two projects will be separate unless an intentional account-migration or shared-auth plan is designed later. No files, settings, or database objects in McCrack Chat or McCrackOS have been changed by this work.
