// POST /functions/v1/verify-otp   body: { "phone": "+15551234567", "otp": "482913" }
import {
  adminClient, corsHeaders, hashOtp, json, MAX_WRONG_ATTEMPTS, normalizePhone,
  publicClient, randomPassword, safeEqual,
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

  const otp = typeof body.otp === "string" ? body.otp.trim() : "";
  if (!/^\d{6}$/.test(otp)) return json(400, { error: "invalid_otp_format" });

  const db = adminClient();

  const { data: row, error: readErr } = await db
    .from("otp_codes")
    .select("code_hash, expires_at, attempts")
    .eq("phone", phone)
    .maybeSingle();
  if (readErr) return json(500, { error: "verify_failed" });
  if (!row) return json(404, { error: "otp_not_found" });

  if (row.attempts >= MAX_WRONG_ATTEMPTS) return json(429, { error: "too_many_attempts" });
  if (new Date(row.expires_at).getTime() < Date.now()) return json(410, { error: "otp_expired" });

  const ok = safeEqual(await hashOtp(phone, otp), row.code_hash);

  if (!ok) {
    const attempts = row.attempts + 1;
    await db.from("otp_codes").update({ attempts }).eq("phone", phone).eq("attempts", row.attempts);
    if (attempts >= MAX_WRONG_ATTEMPTS) return json(429, { error: "too_many_attempts" });
    return json(401, { error: "invalid_otp", attemptsLeft: MAX_WRONG_ATTEMPTS - attempts });
  }

  // Correct code: single use
  await db.from("otp_codes").delete().eq("phone", phone);

  // Find or create the user, then set a fresh one-time password for sign-in
  const password = randomPassword();
  let isNewUser = false;

  const { data: existingId, error: findErr } = await db.rpc("find_user_id_by_phone", { p_phone: phone });
  if (findErr) return json(500, { error: "verify_failed" });

  if (existingId) {
    const { error } = await db.auth.admin.updateUserById(existingId as string, { password, phone_confirm: true });
    if (error) return json(500, { error: "verify_failed" });
  } else {
    const { error } = await db.auth.admin.createUser({ phone, password, phone_confirm: true });
    if (error) return json(500, { error: "verify_failed" });
    isNewUser = true;
  }

  // Sign in to get a normal Supabase session (access + refresh token)
  const { data: signIn, error: signInErr } = await publicClient().auth.signInWithPassword({ phone, password });
  if (signInErr || !signIn.session || !signIn.user) return json(500, { error: "session_failed" });

  const { data: profile } = await db
    .from("profiles")
    .select("role, onboarding_status, driver_status")
    .eq("id", signIn.user.id)
    .maybeSingle();

  const s = signIn.session;
  return json(200, {
    status: "verified",
    isNewUser,
    role: profile?.role ?? null,
    onboardingStatus: profile?.onboarding_status ?? "not_started",
    driverStatus: profile?.driver_status ?? "not_submitted",
    user: { id: signIn.user.id, phone },
    session: {
      accessToken: s.access_token,
      refreshToken: s.refresh_token,
      expiresIn: s.expires_in,
      expiresAt: s.expires_at,
    },
  });
});
