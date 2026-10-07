// webhook_http_test.ts — LOCAL VALIDATION ONLY (never deployed).
//
// Executes the REAL supabase/functions/payments-webhook/index.ts handler
// (its remote imports are remapped by import_map.json to local stubs) and
// drives it over real HTTP on 127.0.0.1. This exercises W0–W8 of the
// provider pipeline at the HTTP layer: method gate, signature
// verification, freshness window, parsing, and RPC argument forwarding.
//
// What this does NOT cover (and must not be claimed): GoTrue JWT
// issuance, real PostgREST transport, the Deno runtime shipped by Supabase
// Edge, provider-side HMAC scheme agreement, and DB-level dedupe (proven
// separately in validate_4_webhook.sql).

import {
  assertEquals,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
// Side-effect import: registers the handler and starts the stub server.
import "../../../functions/payments-webhook/index.ts";
import { shutdownStubServer } from "./stub_server.ts";

const SECRET = "local-test-secret";
const PORT = Number(Deno.env.get("WEBHOOK_TEST_PORT") ?? "8799");
const RPC_LOG = Deno.env.get("WEBHOOK_RPC_LOG") ?? "";
const BASE = `http://127.0.0.1:${PORT}/`;

async function hmacHex(secret: string, raw: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(raw));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

interface Call {
  name: string;
  args: Record<string, unknown>;
}

async function rpcCalls(): Promise<Call[]> {
  if (!RPC_LOG) return [];
  let text = "";
  try {
    text = await Deno.readTextFile(RPC_LOG);
  } catch {
    return [];
  }
  return text.split("\n").filter((l) => l.trim().length > 0).map((l) => JSON.parse(l));
}

async function post(
  body: string,
  opts: { secret?: string | null; signature?: string | null } = {},
): Promise<Response> {
  const secret = opts.secret === undefined ? SECRET : opts.secret;
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (secret !== null) {
    const sig = opts.signature === undefined
      ? await hmacHex(secret, body)
      : opts.signature;
    if (sig !== null) headers["x-signature"] = sig;
  }
  return await fetch(BASE, { method: "POST", headers, body });
}

function nowIso(offsetMs = 0): string {
  return new Date(Date.now() + offsetMs).toISOString();
}

function event(id: string, at: string, extra: Record<string, unknown> = {}) {
  return JSON.stringify({
    provider: "demo_pay",
    event_id: id,
    type: "payment.created",
    resource: {
      at,
      reference: `REF-${id}`,
      status: "pending",
      amount: 500,
      currency: "INR",
    },
    ...extra,
  });
}

async function waitForServer(): Promise<void> {
  for (let i = 0; i < 100; i++) {
    try {
      const s = await fetch(BASE, { method: "GET" });
      await s.text();
      return; // any HTTP response means the listener is up
    } catch {
      await new Promise((r) => setTimeout(r, 50));
    }
  }
  throw new Error("stub server never came up");
}

Deno.test("edge webhook pipeline W0–W8", async (t) => {
  Deno.env.set("PROVIDER_WEBHOOK_SECRET", SECRET);
  Deno.env.set("SUPABASE_URL", "http://127.0.0.1:1/unused");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service-role-test-key");
  await waitForServer();

  await t.step("W8 non-POST is rejected", async () => {
    const r = await fetch(BASE, { method: "GET" });
    assertEquals(r.status, 405);
  });

  await t.step("W1a missing server secret is rejected", async () => {
    Deno.env.set("PROVIDER_WEBHOOK_SECRET", "");
    try {
      // No signature either: the handler must refuse before any crypto.
      const r = await post(event("e-nosecret", nowIso()), {
        secret: null,
        signature: null,
      });
      assertEquals(r.status, 401);
      assertEquals(await r.text(), "missing signature material");
    } finally {
      Deno.env.set("PROVIDER_WEBHOOK_SECRET", SECRET);
    }
  });

  await t.step("W1b missing signature header is rejected", async () => {
    const r = await post(event("e-nosig", nowIso()), { signature: null });
    assertEquals(r.status, 401);
  });

  await t.step("W1c wrong signature is rejected and persists nothing", async () => {
    const before = (await rpcCalls()).length;
    const r = await post(event("e-badsig", nowIso()), { signature: "deadbeef" });
    assertEquals(r.status, 401);
    assertEquals((await rpcCalls()).length, before);
  });

  await t.step("W1d signature of a mutated body is rejected", async () => {
    const good = await hmacHex(SECRET, JSON.stringify({ a: 1 }));
    const r = await post(JSON.stringify({ a: 2 }), { signature: good });
    assertEquals(r.status, 401);
  });

  await t.step("W4 malformed payload is rejected", async () => {
    const before = (await rpcCalls()).length;
    const r = await post("{not json");
    assertEquals(r.status, 400);
    assertEquals((await rpcCalls()).length, before);
  });

  await t.step("W3 stale event is acknowledged but not applied", async () => {
    const before = (await rpcCalls()).length;
    const r = await post(event("e-stale", nowIso(-16 * 60 * 1000)));
    assertEquals(r.status, 200);
    const body = await r.json();
    assertEquals(body.decision, "ignored");
    assertEquals((await rpcCalls()).length, before);
  });

  await t.step("W3b far-future event is also ignored", async () => {
    const before = (await rpcCalls()).length;
    const r = await post(event("e-future", nowIso(20 * 60 * 1000)));
    assertEquals(r.status, 200);
    assertEquals((await r.json()).decision, "ignored");
    assertEquals((await rpcCalls()).length, before);
  });

  await t.step("W0 valid webhook is verified and ingested", async () => {
    const r = await post(event("e-ok", nowIso()));
    assertEquals(r.status, 200);
    const body = await r.json();
    assertEquals(body.ok, true);
    assertEquals(body.decision, "applied");
    const calls = await rpcCalls();
    const last = calls[calls.length - 1];
    assertEquals(last.name, "ingest_provider_event");
    assertEquals(last.args.p_provider, "demo_pay");
    assertEquals(last.args.p_event_id, "e-ok");
    assertEquals(last.args.p_reference, "REF-e-ok");
    assertEquals(last.args.p_status, "pending");
    assertEquals(last.args.p_amount, 500);
    assertEquals(last.args.p_currency, "INR");
  });

  await t.step("W2/W7 duplicate delivery forwards the same dedupe key", async () => {
    const before = (await rpcCalls()).length;
    const r = await post(event("e-ok", nowIso()));
    assertEquals(r.status, 200);
    const calls = await rpcCalls();
    assertEquals(calls.length, before + 1);
    // DB-side dedupe is by (provider, event_id): the handler must pass the
    // identical key on redelivery, never a fresh one.
    assertEquals(calls[calls.length - 1].args.p_event_id, "e-ok");
  });

  await t.step("W5 unknown event type is forwarded verbatim", async () => {
    const r = await post(
      JSON.stringify({
        provider: "demo_pay",
        event_id: "e-unknown",
        type: "payment.mystery",
        resource: { at: nowIso(), reference: "REF-unknown" },
      }),
    );
    assertEquals(r.status, 200);
    const calls = await rpcCalls();
    const last = calls[calls.length - 1];
    assertEquals(last.args.p_event_type, "payment.mystery");
    assertEquals(last.args.p_status, "unknown"); // honest default, never "succeeded"
    assertEquals(last.args.p_amount, null);
  });

  await t.step("W6 out-of-order delivery is forwarded, not reordered client-side", async () => {
    const before = (await rpcCalls()).length;
    const terminal = JSON.stringify({
      provider: "demo_pay",
      event_id: "e-ooo-2",
      type: "payment.succeeded",
      resource: {
        at: nowIso(),
        reference: "REF-ooo",
        status: "succeeded",
        amount: 100,
        currency: "INR",
      },
    });
    const created = JSON.stringify({
      provider: "demo_pay",
      event_id: "e-ooo-1",
      type: "payment.created",
      resource: { at: nowIso(), reference: "REF-ooo", status: "pending" },
    });
    assertEquals((await post(terminal)).status, 200);
    assertEquals((await post(created)).status, 200);
    const calls = await rpcCalls();
    assertEquals(calls.length, before + 2);
    assertEquals(calls[calls.length - 2].args.p_event_id, "e-ooo-2");
    assertEquals(calls[calls.length - 1].args.p_event_id, "e-ooo-1");
  });

  await t.step("database failure returns 500 so the provider retries", async () => {
    // Stub client fails the RPC only for this event type.
    const body = JSON.stringify({
      provider: "demo_pay",
      event_id: "e-db-fail",
      type: "__rpc_error__",
      resource: { at: nowIso(), reference: "REF-db-fail", status: "pending" },
    });
    const r = await post(body);
    assertEquals(r.status, 500);
    const parsed = await r.json();
    assertEquals(parsed.ok, false);
    assertEquals(parsed.error, "simulated rpc failure");
  });

  await shutdownStubServer();
});