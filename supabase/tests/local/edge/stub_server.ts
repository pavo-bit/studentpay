// stub_server.ts — LOCAL TEST HARNESS ONLY (never deployed).
// Stands in for https://deno.land/std@0.224.0/http/server.ts so the real
// supabase/functions/payments-webhook/index.ts can be executed unchanged
// over real HTTP against a stubbed database client.

const handlers: Array<(req: Request) => Response | Promise<Response>> = [];
const servers: Array<{ shutdown: () => Promise<void> }> = [];

export function serve(
  handler: (req: Request) => Response | Promise<Response>,
  _opts?: unknown,
): void {
  handlers.push(handler);
  const port = Number(Deno.env.get("WEBHOOK_TEST_PORT") ?? "8799");
  const server = Deno.serve(
    { port, hostname: "127.0.0.1", onListen: () => {} },
    (req) => handlers[0](req),
  );
  servers.push(server as unknown as { shutdown: () => Promise<void> });
}

export async function shutdownStubServer(): Promise<void> {
  for (const s of servers) {
    try {
      await s.shutdown();
    } catch {
      // already closed
    }
  }
}