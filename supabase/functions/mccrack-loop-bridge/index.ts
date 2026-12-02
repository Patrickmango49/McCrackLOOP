import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST required" }, 405);

  let stage = "startup";
  try {
    stage = "configuration";
    const authUrl = Deno.env.get("MCCRACK_AUTH_URL");
    const authAnon = Deno.env.get("MCCRACK_AUTH_ANON_KEY");
    const loopUrl = Deno.env.get("SUPABASE_URL");
    const loopService = Deno.env.get("LOOP_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!authUrl || !authAnon || !loopUrl || !loopService) {
      return json({ error: "Server secrets are not configured." }, 500);
    }

    stage = "request authentication";
    const header = req.headers.get("Authorization") || "";
    const token = header.replace(/^Bearer\s+/i, "").trim();
    if (!token) return json({ error: "Sign in with your McCrack account first." }, 401);

    // Validate the token against the existing McCrack Chat Auth project.
    const authClient = createClient(authUrl, authAnon, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: authData, error: authError } = await authClient.auth.getUser(token);
    if (authError || !authData.user) return json({ error: "Your McCrack session is invalid or expired." }, 401);

    const user = authData.user;
    stage = "Loop database connection";
    const loop = createClient(loopUrl, loopService, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    // Copy only public profile fields from the authenticated McCrack profile.
    const profileClient = createClient(authUrl, authAnon, {
      global: { headers: { Authorization: `Bearer ${token}` } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    stage = "McCrack profile lookup";
    const { data: oldProfile } = await profileClient
      .from("profiles")
      .select("username,display_name,avatar_url,bio,banner_url")
      .eq("id", user.id)
      .maybeSingle();

    const usernameBase = String(oldProfile?.username || user.user_metadata?.username || `loop_${user.id.replaceAll("-", "").slice(0, 12)}`)
      .toLowerCase().replace(/[^a-z0-9_.]/g, "").slice(0, 24);
    const profile = {
      id: user.id,
      username: usernameBase.length >= 3 ? usernameBase : `loop_${user.id.replaceAll("-", "").slice(0, 12)}`,
      display_name: oldProfile?.display_name || user.user_metadata?.display_name || user.email?.split("@")[0] || "McCrack user",
      avatar_url: oldProfile?.avatar_url || null,
      bio: oldProfile?.bio || "",
      banner_url: oldProfile?.banner_url || null,
      updated_at: new Date().toISOString(),
    };
    stage = "Loop profile sync";
    let { error: profileError } = await loop.from("profiles").upsert(profile, { onConflict: "id" });
    // A username may already belong to a different Loop profile. Retry with a
    // stable ID-derived username rather than failing the entire sign-in.
    if (profileError && (profileError.code === "23505" || /duplicate key|unique constraint/i.test(profileError.message || ""))) {
      profile.username = "loop_" + user.id.replaceAll("-", "").slice(0, 18);
      const retry = await loop.from("profiles").upsert(profile, { onConflict: "id" });
      profileError = retry.error;
    }
    if (profileError) throw profileError;

    stage = "request parsing";
    const body = await req.json();
    const action = String(body?.action || "");

    if (action === "profile") return json({ user: { id: user.id, email: user.email }, profile });

    if (action === "feed") {
      stage = "feed query";
      const { data, error } = await loop.from("posts")
        .select("id,author_id,body,media_url,media_type,thumbnail_url,visibility,created_at,profiles(username,display_name,avatar_url)")
        .eq("visibility", "public").order("created_at", { ascending: false }).limit(50);
      if (error) throw error;
      return json({ posts: data || [] });
    }

    if (action === "create_post") {
      stage = "post creation";
      const bodyText = String(body?.body || "").slice(0, 5000);
      const mediaUrl = body?.media_url ? String(body.media_url) : null;
      const mediaType = ["text", "image", "video"].includes(body?.media_type) ? body.media_type : "text";
      if (!bodyText.trim() && !mediaUrl) return json({ error: "Add text or media before posting." }, 400);
      const { data, error } = await loop.from("posts").insert({
        author_id: user.id, body: bodyText, media_url: mediaUrl, media_type: mediaType,
        visibility: "public",
      }).select().single();
      if (error) throw error;
      return json({ post: data }, 201);
    }

    if (action === "delete_post") {
      stage = "post deletion";
      const postId = String(body?.post_id || "");
      const { data, error } = await loop.from("posts").delete()
        .eq("id", postId).eq("author_id", user.id).select("id").maybeSingle();
      if (error) throw error;
      if (!data) return json({ error: "Post not found or you do not own it." }, 404);
      return json({ deleted: true });
    }

    if (action === "like" || action === "unlike") {
      stage = "post reaction";
      const postId = String(body?.post_id || "");
      if (action === "like") {
        const { error } = await loop.from("post_likes").upsert({ post_id: postId, user_id: user.id });
        if (error) throw error;
      } else {
        const { error } = await loop.from("post_likes").delete().eq("post_id", postId).eq("user_id", user.id);
        if (error) throw error;
      }
      return json({ ok: true });
    }

    if (action === "comment") {
      stage = "comment creation";
      const postId = String(body?.post_id || "");
      const comment = String(body?.body || "").trim();
      if (!comment || comment.length > 2000) return json({ error: "Comments must be 1–2,000 characters." }, 400);
      const { data, error } = await loop.from("post_comments")
        .insert({ post_id: postId, author_id: user.id, body: comment }).select().single();
      if (error) throw error;
      return json({ comment: data }, 201);
    }

    return json({ error: "Unknown action." }, 400);
  } catch (error) {
    console.error("McCrackLOOP bridge error at " + stage + ":", error);
    const detail = error instanceof Error ? error.message : String(error);
    return json({ error: detail || "Unexpected server error.", stage }, 500);
  }
});
