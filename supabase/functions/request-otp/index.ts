// POST /functions/v1/request-otp   body: { "phone": "+15551234567" }
import {
  adminClient, corsHeaders, generateOtp, hashOtp, isDemoMode, json, normalizePhone,
  OTP_TTL_SECONDS, RESEND_AFTER_SECONDS, sendSms,
} from "../_shared/otp.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json(400, { error: "invalid_body" });
  }

  // Only numbers of an enabled country in public.phone_countries.
  const phone = await normalizePhone(body.phone);
  if (!phone) return json(400, { error: "invalid_phone" });

  const db = adminClient();

  // 30-second resend gap
  const { data: existing, error: readErr } = await db
    .from("otp_codes")
    .select("last_sent_at")
    .eq("phone", phone)
    .maybeSingle();
  if (readErr) return json(500, { error: "otp_failed" });

  if (existing) {
    const elapsed = (Date.now() - new Date(existing.last_sent_at).getTime()) / 1000;
    if (elapsed < RESEND_AFTER_SECONDS) {
      return json(429, { error: "resend_too_soon", retryAfter: Math.ceil(RESEND_AFTER_SECONDS - elapsed) });
    }
  }

  // New OTP replaces any previous one and resets wrong attempts
  const otp = generateOtp();
  const now = new Date();
  const { error: writeErr } = await db.from("otp_codes").upsert({
    phone,
    code_hash: await hashOtp(phone, otp),
    expires_at: new Date(now.getTime() + OTP_TTL_SECONDS * 1000).toISOString(),
    attempts: 0,
    last_sent_at: now.toISOString(),
  });
  if (writeErr) return json(500, { error: "otp_failed" });

  if (await isDemoMode()) {
    return json(200, { status: "otp_sent", expiresIn: OTP_TTL_SECONDS, resendAfter: RESEND_AFTER_SECONDS, otp });
  }

  const result = await sendSms(phone, otp);
  if (result !== "sent") {
    // Drop the unsent code so the user isn't held by the resend gap.
    await db.from("otp_codes").delete().eq("phone", phone);
    return result === "not_configured"
      ? json(503, { error: "sms_not_configured" })
      : json(502, { error: "otp_failed" });
  }
  return json(200, { status: "otp_sent", expiresIn: OTP_TTL_SECONDS, resendAfter: RESEND_AFTER_SECONDS });
});
