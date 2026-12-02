// Shared helpers for request-otp and verify-otp
import { createClient } from "npm:@supabase/supabase-js@2";

export const OTP_LENGTH = 6;
export const OTP_TTL_SECONDS = 300;        // 5 minutes
export const RESEND_AFTER_SECONDS = 30;    // must match the app's resend timer
export const MAX_WRONG_ATTEMPTS = 5;

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

// Test mode: no SMS, and request-otp returns the code to the app.
// On when public.app_settings.otp_sms_enabled = 0, or the OTP_DEMO_MODE
// secret is "true". A missing row or failed read means live SMS, so an
// outage never starts handing codes out.
export const isDemoMode = async (): Promise<boolean> => {
  if ((Deno.env.get("OTP_DEMO_MODE") ?? "false").toLowerCase() === "true") return true;
  const { data, error } = await adminClient()
    .from("app_settings")
    .select("value")
    .eq("key", "otp_sms_enabled")
    .maybeSingle();
  if (error) {
    console.error("otp_sms_enabled read failed, sending SMS", error.message);
    return false;
  }
  return data != null && Number(data.value) === 0;
};

// Admin client: bypasses RLS. Never exposed to the app.
export const adminClient = () =>
  createClient(SUPABASE_URL, SERVICE_ROLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

// Public client: used only to sign the user in and get a normal session.
export const publicClient = () =>
  createClient(SUPABASE_URL, ANON_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

// Allowed countries live in public.phone_countries (enabled rows), checked by
// public.phone_is_allowed(). These rules (US, India) are used only when that
// check can't run, so sign-in never goes down with it.
const FALLBACK_PHONE_RULES: RegExp[] = [
  /^\+1\d{10}$/,
  /^\+91[6-9]\d{9}$/,
];

export const normalizePhone = async (value: unknown): Promise<string | null> => {
  if (typeof value !== "string") return null;
  const phone = value.replace(/[\s\-()]/g, "");
  if (!/^\+\d{6,15}$/.test(phone)) return null;
  const { data, error } = await adminClient().rpc("phone_is_allowed", { p_phone: phone });
  if (error) {
    console.error("phone_is_allowed failed, using fallback rules", error.message);
    return FALLBACK_PHONE_RULES.some((re) => re.test(phone)) ? phone : null;
  }
  return data === true ? phone : null;
};

export const generateOtp = (): string => {
  // Unbiased 6-digit code from a secure random source
  const max = 10 ** OTP_LENGTH;
  const limit = Math.floor(0xffffffff / max) * max;
  const buf = new Uint32Array(1);
  do {
    crypto.getRandomValues(buf);
  } while (buf[0] >= limit);
  return (buf[0] % max).toString().padStart(OTP_LENGTH, "0");
};

// HMAC-SHA256 of phone + code, keyed with the service role key
export const hashOtp = async (phone: string, otp: string): Promise<string> => {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(SERVICE_ROLE_KEY),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${phone}:${otp}`));
  return Array.from(new Uint8Array(sig)).map((b) => b.toString(16).padStart(2, "0")).join("");
};

export const safeEqual = (a: string, b: string): boolean => {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
};

export const randomPassword = (): string => {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return btoa(String.fromCharCode(...bytes)).replace(/[+/=]/g, "").slice(0, 40) + "Aa1!";
};

// SMS via the Telnyx Messages API (https://developers.telnyx.com/api/messaging/send-message).
// Secrets:
//   TELNYX_API_KEY               required
//   TELNYX_FROM_NUMBER           E.164 number on the messaging profile, or an
//                                alphanumeric sender ID where the country allows it
//   TELNYX_MESSAGING_PROFILE_ID  optional; lets Telnyx pick a number from the
//                                profile's pool (needed when FROM is not set)
// "not_configured" = secrets missing; "failed" = Telnyx rejected or was unreachable.
export type SmsResult = "sent" | "not_configured" | "failed";

const TELNYX_MESSAGES_URL = "https://api.telnyx.com/v2/messages";

export const sendSms = async (phone: string, otp: string): Promise<SmsResult> => {
  const apiKey = Deno.env.get("TELNYX_API_KEY");
  const from = Deno.env.get("TELNYX_FROM_NUMBER");
  const profileId = Deno.env.get("TELNYX_MESSAGING_PROFILE_ID");
  if (!apiKey || (!from && !profileId)) return "not_configured";

  const minutes = Math.round(OTP_TTL_SECONDS / 60);
  const payload: Record<string, string> = {
    to: phone,
    text: `${otp} is your RideHuddleAI verification code. It expires in ${minutes} minutes. Do not share it with anyone.`,
  };
  if (from) payload.from = from;
  if (profileId) payload.messaging_profile_id = profileId;

  try {
    const res = await fetch(TELNYX_MESSAGES_URL, {
      method: "POST",
      headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json" },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) {
      // Log Telnyx's error codes/details, never the OTP itself.
      const detail = await res.text().catch(() => "");
      console.error(`telnyx send failed: ${res.status} ${detail.slice(0, 500)}`);
      return "failed";
    }
    return "sent";
  } catch (e) {
    console.error("telnyx send error", e instanceof Error ? e.message : e);
    return "failed";
  }
};
