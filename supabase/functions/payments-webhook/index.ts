// supabase/functions/payments-webhook/index.ts
//
// Provider webhook intake. DEPLOY NOTE: this file is authored but NOT
// deployed — no provider account, webhook secret, or staging project is
// available in this checkout. Deploy with:
//   supabase functions deploy payments-webhook --no-verify-jwt
// and set PROVIDER_WEBHOOK_SECRET + SUPABASE_SERVICE_ROLE_KEY.
//
// Pipeline (mirrors WebhookPipeline in lib/core/payment/):
//   1. read raw body bytes (exact bytes feed HMAC — never re-serialized JSON)
//   2. HMAC-SHA256(secret, raw) == x-signature header (constant-time)
//   3. |timestamp - now| <= 15 min (replay window)
//   4. ingest_provider_event(...) — DB unique constraint dedupes
//      concurrent duplicates; forward-only status merge handles order
//   5. always 200 on verified intake (even duplicates) so providers stop
//      retrying; 4xx only for unverifiable payloads.

import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.117.3";

const MAX_AGE_MS = 15 * 60 * 1000;

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

async function hmacHex(secret: string, raw: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(raw),
  );
  return [...new Uint8Array(sig)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("method not allowed", { status: 405 });
  }
  const secret = Deno.env.get("PROVIDER_WEBHOOK_SECRET") ?? "";
  const signature = req.headers.get("x-signature") ?? "";
  const raw = await req.text();
  if (!secret || !signature) {
    return new Response("missing signature material", { status: 401 });
  }
  const expected = await hmacHex(secret, raw);
  if (!timingSafeEqual(expected, signature.toLowerCase())) {
    return new Response("bad signature", { status: 401 });
  }

  let body: Record<string, unknown>;
  try {
    body = JSON.parse(raw) as Record<string, unknown>;
  } catch {
    return new Response("malformed body", { status: 400 });
  }

  const resource = body["resource"] as Record<string, unknown> | undefined;
  const provider = typeof body["provider"] === "string"
    ? body["provider"].trim()
    : "";
  const eventId = typeof body["event_id"] === "string"
    ? body["event_id"].trim()
    : "";
  const eventType = typeof body["type"] === "string"
    ? body["type"].trim()
    : "";
  const reference = typeof resource?.["reference"] === "string"
    ? resource["reference"].trim()
    : "";
  if (!provider || !eventId || !eventType || !reference) {
    return new Response("missing required event fields", { status: 400 });
  }

  const atRaw = resource?.["at"];
  const atMs = typeof atRaw === "string"
    ? Date.parse(atRaw)
    : typeof atRaw === "number"
    ? atRaw * 1000
    : NaN;
  if (!Number.isFinite(atMs) || Math.abs(Date.now() - atMs) > MAX_AGE_MS) {
    // Stale: acknowledge without applying (matches client pipeline).
    return Response.json({ ok: true, decision: "ignored" });
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
  );
  const { data, error } = await supabase.rpc("ingest_provider_event", {
    p_provider: provider,
    p_event_id: eventId,
    p_event_type: eventType,
    p_reference: reference,
    p_status: String(
      (resource?.["status"] as string | undefined) ?? "unknown",
    ),
    p_amount: typeof resource?.["amount"] === "number"
      ? resource?.["amount"] as number
      : null,
    p_currency: typeof resource?.["currency"] === "string"
      ? resource?.["currency"] as string
      : null,
    p_provider_at: Number.isFinite(atMs)
      ? new Date(atMs).toISOString()
      : null,
    p_payload: body,
  });
  if (error) {
    const isBadInput = typeof error.code === "string" &&
      (error.code.startsWith("22") || error.code.startsWith("23"));
    if (isBadInput) {
      return Response.json({ ok: false, error: "invalid payload" }, {
        status: 400,
      });
    }
    // 500 → provider retries; ingest is idempotent so retries are safe.
    return Response.json({ ok: false, error: error.message }, { status: 500 });
  }
  return Response.json({ ok: true, decision: "applied", event: data?.id });
});
