import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2.112.3";

const VAPID_PUBLIC_KEY = "BBz90qCE7WB3_BLth-2t9wjVIcMi1m0clyj5RYg3u6Md2Lu33VOnhXqAi7upGU7caOdT1-gTspOLLz6wN6vzgT4";
const SAFE_TITLE = "مدرسة الحسينية الثانوية العسكرية";
const SAFE_BODY = "لديك إشعار إداري جديد. افتح النظام بعد تسجيل الدخول.";
const APP_URL = "https://ahned-515.github.io/husseiniya-attendance-system/";

function equalSecret(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function allowedPushEndpoint(endpoint: string): boolean {
  try {
    const url = new URL(endpoint);
    if (url.protocol !== "https:") return false;
    const host = url.hostname.toLowerCase();
    return host === "fcm.googleapis.com" ||
      host.endsWith(".push.services.mozilla.com") ||
      host === "updates.push.services.mozilla.com" ||
      host.endsWith(".push.apple.com") ||
      host === "web.push.apple.com" ||
      host.endsWith(".notify.windows.com");
  } catch {
    return false;
  }
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return Response.json({ error: "Method not allowed" }, { status: 405 });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  let adminKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!adminKey) {
    const secretKeysRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
    if (secretKeysRaw) {
      try { adminKey = JSON.parse(secretKeysRaw).default ?? ""; } catch { /* remain unconfigured */ }
    }
  }
  if (!supabaseUrl || !adminKey) {
    return Response.json({ error: "Server configuration incomplete" }, { status: 503 });
  }

  const admin = createClient(supabaseUrl, adminKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: secrets, error: secretError } = await admin.rpc("get_web_push_runtime_secrets");
  if (secretError || !secrets?.vapid_private_key || !secrets?.webhook_secret) {
    console.error("Web Push secret lookup failed", secretError?.message);
    return Response.json({ error: "Push service is not configured" }, { status: 503 });
  }

  const suppliedSecret = req.headers.get("x-webhook-secret") ?? "";
  if (!equalSecret(suppliedSecret, secrets.webhook_secret)) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }

  let payload: any;
  try {
    const raw = await req.text();
    if (raw.length > 12000) return Response.json({ error: "Payload too large" }, { status: 413 });
    payload = JSON.parse(raw);
  } catch {
    return Response.json({ error: "Invalid JSON" }, { status: 400 });
  }

  const notificationId = payload?.record?.id;
  const recipientId = payload?.record?.recipient_user_id;
  if (payload?.type !== "INSERT" || payload?.schema !== "public" ||
      payload?.table !== "notifications" || typeof notificationId !== "string" ||
      typeof recipientId !== "string") {
    return Response.json({ error: "Invalid notification event" }, { status: 400 });
  }

  const { data: notification, error: notificationError } = await admin
    .from("notifications")
    .select("id,recipient_user_id")
    .eq("id", notificationId)
    .eq("recipient_user_id", recipientId)
    .maybeSingle();

  if (notificationError || !notification) {
    return Response.json({ ok: true, sent: 0, reason: "Notification not found" });
  }

  const { data: subscriptions, error: subscriptionError } = await admin
    .from("web_push_subscriptions")
    .select("id,endpoint,p256dh,auth_secret")
    .eq("user_id", recipientId);

  if (subscriptionError) {
    console.error("Subscription lookup failed", subscriptionError.message);
    return Response.json({ error: "Could not load subscriptions" }, { status: 500 });
  }

  if (!subscriptions?.length) return Response.json({ ok: true, sent: 0 });

  webpush.setVapidDetails(
    "https://ahned-515.github.io/husseiniya-attendance-system/",
    VAPID_PUBLIC_KEY,
    secrets.vapid_private_key,
  );

  const message = JSON.stringify({ title: SAFE_TITLE, body: SAFE_BODY, url: APP_URL });
  let sent = 0;
  let removed = 0;

  await Promise.all(subscriptions.map(async (item: any) => {
    if (!allowedPushEndpoint(item.endpoint)) {
      await admin.from("web_push_subscriptions").delete().eq("id", item.id);
      removed++;
      return;
    }

    try {
      await webpush.sendNotification({
        endpoint: item.endpoint,
        keys: { p256dh: item.p256dh, auth: item.auth_secret },
      }, message, { TTL: 3600, urgency: "normal" });
      sent++;
    } catch (error: any) {
      const status = error?.statusCode;
      if (status === 404 || status === 410) {
        await admin.from("web_push_subscriptions").delete().eq("id", item.id);
        removed++;
      } else {
        console.error("Web Push delivery failed", status ?? "unknown");
      }
    }
  }));

  return Response.json({ ok: true, sent, removed });
});