import { afterEach, describe, expect, it, vi } from "vitest";
import { createSeaproof, Diagnostics, installCapture, redactUrl } from "../src";

const apiKey = "sp_" + "a".repeat(43);
const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

describe("diagnostics", () => {
  let uninstall = () => {};
  afterEach(() => uninstall());

  it("redacts query values but keeps keys", () => {
    expect(redactUrl("https://shop.test/search?q=kim@example.com&token=abc")).toBe("https://shop.test/search?q=*&token=*");
    expect(redactUrl("https://shop.test/cart")).toBe("https://shop.test/cart");
  });

  it("keeps the newest entries", () => {
    const d = new Diagnostics(2);
    d.add("log", "one");
    d.add("log", "two");
    d.add("log", "three");
    expect(d.list().map((e) => e.message)).toEqual(["two", "three"]);
  });

  it("records console output, fetch calls and uncaught errors, and restores them", async () => {
    const realFetch = vi.fn(async () => new Response("{}", { status: 404 }));
    window.fetch = realFetch as unknown as typeof fetch;
    const originalLog = console.log;
    const d = new Diagnostics();
    uninstall = installCapture(d, { ignoreUrl: (u) => u.startsWith("https://api.seaproof.test") });

    console.log("loaded", { items: 2 });
    await fetch("https://shop.test/api/cart?session=secret", { method: "post" });
    await fetch("https://api.seaproof.test/api/v1/sdk/whoami");
    window.dispatchEvent(new ErrorEvent("error", { message: "boom", error: new Error("boom") }));

    const entries = d.list();
    expect(entries.map((e) => e.kind)).toEqual(["console", "network", "error"]);
    expect(entries[0]!.message).toBe('loaded {"items":2}');
    expect(entries[1]).toMatchObject({ method: "POST", url: "https://shop.test/api/cart?session=*", status: 404 });
    expect(entries[2]!.message).toBe("boom");

    uninstall();
    uninstall = () => {};
    expect(console.log).toBe(originalLog);
    expect(window.fetch).toBe(realFetch);
  });

  it("attaches diagnostics for testers and sends uncaught errors to the Errors page", async () => {
    const bodies: Record<string, unknown>[] = [];
    const batches: { events: Record<string, unknown>[] }[] = [];
    const sdkFetch = vi.fn(async (url: string, init: RequestInit) => {
      if (url.endsWith("/whoami")) return json(200, { projectId: "p1", projectName: "Shop", environment: "test" });
      if (url.endsWith("/api/v1/sdk/errors")) {
        batches.push(JSON.parse(init.body as string) as { events: Record<string, unknown>[] });
        return json(202, { accepted: 1, stored: 1 });
      }
      if (url.endsWith("/api/v1/sdk/feedback")) {
        const body = JSON.parse(init.body as string) as { attachments: unknown[] };
        bodies.push(body);
        return json(201, { id: "f1", number: bodies.length, uploads: body.attachments.map((_, i) => ({ attachmentId: `a${i}`, method: "PUT", url: `https://storage.test/${i}`, headers: {} })) });
      }
      return new Response(null, { status: 200 });
    });
    const client = createSeaproof({ apiKey, endpoint: "https://api.test", fetch: sdkFetch as unknown as typeof fetch });
    uninstall = () => client.dispose();
    expect(client.isTesterMode).toBe(false);

    // Before the environment is known the error waits; a test environment then sends it.
    client.log("opened cart");
    window.dispatchEvent(new ErrorEvent("error", { message: "Uncaught TypeError: x is undefined", error: new TypeError("x is undefined") }));
    await client.start();
    expect(client.isTesterMode).toBe(true);
    await vi.waitFor(() => expect(batches).toHaveLength(1));
    const event = batches[0]!.events[0]!;
    expect(event).toMatchObject({ type: "TypeError", message: "x is undefined", handled: false, sessionId: client.sessionId });
    expect(event.breadcrumbs).toEqual([{ at: expect.any(String), kind: "log", message: "opened cart" }]);
    expect(bodies).toHaveLength(0);

    await client.submit({ description: "Broken" });
    expect(bodies[0]!.attachments).toEqual([{ kind: "log", fileName: "diagnostics.ndjson", contentType: "application/x-ndjson", sizeBytes: expect.any(Number) }]);
    expect(bodies[0]!.context).toMatchObject({ sessionId: client.sessionId });

    client.captureException(new RangeError("too far"), { fingerprint: "paging" });
    // Errors are gathered for a second before they are sent together.
    await vi.waitFor(() => expect(batches).toHaveLength(2), { timeout: 3000 });
    expect(batches[1]!.events[0]).toMatchObject({ type: "RangeError", handled: true, fingerprint: "paging" });
  });

  it("keeps errors from production keys unless reportErrors is set", async () => {
    const sent: string[] = [];
    const sdkFetch = vi.fn(async (url: string) => {
      if (url.endsWith("/whoami")) return json(200, { projectId: "p1", projectName: "Shop", environment: "production" });
      sent.push(url);
      return json(202, { accepted: 1, stored: 1 });
    });
    const client = createSeaproof({ apiKey, endpoint: "https://api.test", fetch: sdkFetch as unknown as typeof fetch });
    uninstall = () => client.dispose();
    client.captureException(new Error("early"));
    await client.start();
    client.captureException(new Error("late"));
    await new Promise((r) => setTimeout(r, 20));
    expect(sent).toEqual([]);
  });
});
