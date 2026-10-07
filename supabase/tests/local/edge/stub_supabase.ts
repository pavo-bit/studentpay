// stub_supabase.ts — LOCAL TEST HARNESS ONLY (never deployed).
// Stands in for https://esm.sh/@supabase/supabase-js@2. Records every RPC
// call so tests can assert exactly what the webhook handler persists, and
// can simulate a database failure.

export interface RpcCall {
  name: string;
  args: Record<string, unknown>;
}

// `data` is typed loosely on purpose: the real supabase-js `.rpc()` returns
// `any`, and the handler must type-check against that shape, not against a
// stricter stand-in.
export interface RpcResult {
  // deno-lint-ignore no-explicit-any
  data: any;
  error: { message: string } | null;
}

export interface StubClient {
  url: string;
  key: string;
  rpc(name: string, args: Record<string, unknown>): Promise<RpcResult>;
}

export function createClient(url: string, key: string): StubClient {
  const logPath = Deno.env.get("WEBHOOK_RPC_LOG");
  return {
    url,
    key,
    async rpc(name: string, args: Record<string, unknown>) {
      if (logPath) {
        await Deno.writeTextFile(
          logPath,
          JSON.stringify({ name, args } satisfies RpcCall) + "\n",
          { append: true },
        );
      }
      if (args.p_event_type === "__rpc_error__") {
        return { data: null, error: { message: "simulated rpc failure" } };
      }
      return { data: { id: "event-uuid-from-db" }, error: null };
    },
  };
}