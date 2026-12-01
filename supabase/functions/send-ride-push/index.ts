// send-ride-push — sends one ride notification to one member's phones (FCM).
//
// Called by the database (public.send_push, via pg_net) whenever a ride event
// happens, with the header `x-webhook-secret: <RIDE_PUSH_WEBHOOK_SECRET>`.
// The database decides who gets what and writes the copy (the same wording as
// get_my_notifications), so this function only delivers:
//
//   POST { userId, kind, requestId, title, body }
//
// Kinds — for the member who asked for the ride: offer_received, ride_started,
// driver_at_pickup, ride_arrived, driver_cancelled, ride_cancelled.
// For the Ride Partner: ride_request, drive_booked, drive_cancelled,
// offer_declined, ride_cancelled.
// See docs/backend/2026-12-01_push_notifications.sql.
//
// Sends through FCM HTTP v1 to every token in `public.push_tokens` for
// `userId` and deletes the tokens FCM reports as no longer valid.
//
// Secrets / env:
//   SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY   (provided by Supabase)
//   FCM_SERVICE_ACCOUNT        Firebase service-account JSON (whole file)
//   RIDE_PUSH_WEBHOOK_SECRET   same value as the vault secret ride_push_secret
//
// Deploy: supabase functions deploy send-ride-push --no-verify-jwt
// Setup:  docs/backend/2026-11-10_push_setup.md

import { createClient } from "npm:@supabase/supabase-js@2";

type Row = Record<string, unknown>;

interface PushEvent {
  userId: string;
  kind: string;
  requestId: string;
  title: string;
  body: string;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
}

const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token";
/** Android channel created by the app (NotificationsApiConstants). */
const ANDROID_CHANNEL_ID = "ride_alerts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

const text = (value: unknown) => (typeof value === "string" ? value.trim() : "");

// ---------------------------------------------------------------- entry point

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const secret = Deno.env.get("RIDE_PUSH_WEBHOOK_SECRET") ?? "";
  if (!secret || !safeEqual(req.headers.get("x-webhook-secret") ?? "", secret)) {
    return json({ error: "unauthorized" }, 401);
  }

  let raw: Row;
  try {
    raw = await req.json();
  } catch {
    return json({ error: "invalid_json" }, 400);
  }
  const event: PushEvent = {
    userId: text(raw.userId),
    kind: text(raw.kind),
    requestId: text(raw.requestId),
    title: text(raw.title),
    body: text(raw.body),
  };
  if (!event.userId || !event.kind || !event.title) {
    return json({ skipped: "missing_fields" });
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false, autoRefreshToken: false } },
  );

  const { data: tokenRows, error: tokenError } = await supabase
    .from("push_tokens")
    .select("token")
    .eq("user_id", event.userId);
  if (tokenError) {
    console.error("push_tokens lookup failed", tokenError);
    return json({ error: "token_lookup_failed" }, 500);
  }
  const tokens: string[] = ((tokenRows ?? []) as Row[]).map((r) => String(r.token));
  if (tokens.length === 0) return json({ skipped: "no_tokens", kind: event.kind });

  let account: ServiceAccount;
  try {
    account = JSON.parse(Deno.env.get("FCM_SERVICE_ACCOUNT") ?? "");
  } catch {
    console.error("FCM_SERVICE_ACCOUNT is missing or not JSON");
    return json({ error: "fcm_not_configured" }, 500);
  }

  let accessToken: string;
  try {
    accessToken = await googleAccessToken(account);
  } catch (error) {
    console.error("Google OAuth failed", error);
    return json({ error: "fcm_auth_failed" }, 500);
  }

  // Same id as the app's in-app alert for this event, so the push and the
  // app's own notification replace each other instead of showing twice.
  const alertId = `${event.kind}:${event.requestId}`;
  const results = await Promise.all(
    tokens.map((token) => sendToToken(account.project_id, accessToken, token, event, alertId)),
  );

  const stale = results.filter((r) => r.stale).map((r) => r.token);
  if (stale.length > 0) {
    const { error } = await supabase.from("push_tokens").delete().in("token", stale);
    if (error) console.error("stale token cleanup failed", error);
  }

  const summary = {
    kind: event.kind,
    requestId: event.requestId,
    sent: results.filter((r) => r.ok).length,
    failed: results.filter((r) => !r.ok).length,
    removed: stale.length,
  };
  console.log(JSON.stringify(summary));
  return json(summary);
});

// ---------------------------------------------------------------- FCM HTTP v1

interface SendResult {
  token: string;
  ok: boolean;
  /** FCM says the token is gone: delete it. */
  stale: boolean;
}

async function sendToToken(
  projectId: string,
  accessToken: string,
  token: string,
  event: PushEvent,
  alertId: string,
): Promise<SendResult> {
  const message = {
    message: {
      token,
      notification: { title: event.title, body: event.body },
      // Read by the app on tap (RideAlertPayload.fromData).
      data: { kind: event.kind, requestId: event.requestId },
      android: {
        priority: "HIGH",
        notification: {
          channel_id: ANDROID_CHANNEL_ID,
          sound: "default",
          tag: alertId,
        },
      },
      apns: {
        headers: {
          "apns-priority": "10",
          "apns-collapse-id": String(notificationId(alertId)),
        },
        payload: { aps: { sound: "default" } },
      },
    },
  };

  const res = await fetch(
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(message),
    },
  );
  if (res.ok) return { token, ok: true, stale: false };
  if (res.status === 401) cachedToken = null; // retried on the next event

  const body = await res.json().catch(() => ({}));
  const error = (body as { error?: Row }).error ?? {};
  const status = String(error.status ?? "");
  const details = Array.isArray(error.details) ? (error.details as Row[]) : [];
  const errorCode = details.map((d) => String(d.errorCode ?? "")).find((c) => c) ?? "";
  const messageText = String(error.message ?? "");
  // UNREGISTERED: app uninstalled / token rotated. INVALID_ARGUMENT only
  // when it's about the token itself (not a payload bug, which would
  // otherwise wipe every token).
  const stale = errorCode === "UNREGISTERED" ||
    status === "NOT_FOUND" ||
    ((errorCode === "INVALID_ARGUMENT" || status === "INVALID_ARGUMENT") &&
      /registration token/i.test(messageText));
  console.error("FCM send failed", res.status, status, errorCode, messageText);
  return { token, ok: false, stale };
}

/**
 * Same 31-bit FNV-1a hash as RideAlertNotificationId.of in the app
 * (lib/ride_tracking/core/utils/ride_alert_payload.dart).
 */
function notificationId(alertId: string): number {
  let hash = 0x811c9dc5;
  for (let i = 0; i < alertId.length; i++) {
    hash = Math.imul(hash ^ alertId.charCodeAt(i), 0x01000193) >>> 0;
  }
  return hash & 0x7fffffff;
}

// ---------------------------------------------------------------- Google OAuth

let cachedToken: { value: string; expiresAt: number } | null = null;

/** OAuth access token for FCM, from a service-account JWT (RS256). */
async function googleAccessToken(account: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedToken && cachedToken.expiresAt - 60 > now) return cachedToken.value;

  const tokenUri = account.token_uri ?? GOOGLE_TOKEN_URL;
  const header = { alg: "RS256", typ: "JWT" };
  const claims = {
    iss: account.client_email,
    scope: FCM_SCOPE,
    aud: tokenUri,
    iat: now,
    exp: now + 3600,
  };
  const unsigned = `${base64url(JSON.stringify(header))}.${base64url(JSON.stringify(claims))}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(account.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  );
  const assertion = `${unsigned}.${base64url(new Uint8Array(signature))}`;

  const res = await fetch(tokenUri, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!res.ok) {
    throw new Error(`Google token exchange failed: ${res.status} ${await res.text()}`);
  }
  const data = await res.json() as { access_token: string; expires_in?: number };
  cachedToken = { value: data.access_token, expiresAt: now + (data.expires_in ?? 3600) };
  return data.access_token;
}

function pemToDer(pem: string): ArrayBuffer {
  const b64 = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\\n/g, "")
    .replace(/\s+/g, "");
  const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  return bytes.buffer;
}

function base64url(input: string | Uint8Array): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** Length-safe string comparison for the webhook secret. */
function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
