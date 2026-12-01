// POST /functions/v1/delete-kid   body (JSON): { "kidId": "<uuid>" }   login required
//
// Refused (409) when the member is on a ride that's open, booked or on the
// way (kid_has_active_ride), or is the account holder (cannot_remove_self);
// both come from triggers on public.kids.
import { adminClient, corsHeaders, json } from "../_shared/otp.ts";
import { getAuthUser } from "../_shared/auth.ts";
import { isUuid, KID_PHOTO_BUCKET } from "../_shared/kids.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  const user = await getAuthUser(req);
  if (!user) return json(401, { error: "not_authenticated" });

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json(400, { error: "invalid_body" });
  }
  const kidId = typeof body.kidId === "string" ? body.kidId.trim() : "";
  if (!kidId) return json(400, { error: "missing_field", field: "kidId" });
  if (!isUuid(kidId)) return json(400, { error: "invalid_field", field: "kidId" });

  const db = adminClient();
  const { data: kid } = await db.from("kids").select("id, photo_path, school_id_card_path")
    .eq("id", kidId).eq("parent_id", user.id).maybeSingle();
  if (!kid) return json(404, { error: "kid_not_found" });

  const { error } = await db.from("kids").delete().eq("id", kid.id);
  if (error) {
    const message = String(error.message ?? "");
    for (const code of ["kid_has_active_ride", "cannot_remove_self"]) {
      if (message.includes(code)) return json(409, { error: code });
    }
    return json(500, { error: "delete_failed" });
  }
  const files = [kid.photo_path, kid.school_id_card_path].filter((f): f is string => !!f);
  if (files.length) await db.storage.from(KID_PHOTO_BUCKET).remove(files);

  return json(200, { status: "deleted", kidId: kid.id });
});
