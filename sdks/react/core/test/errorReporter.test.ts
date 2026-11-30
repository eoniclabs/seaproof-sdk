import { afterEach, describe, expect, it, vi } from "vitest";
import { breadcrumbsFrom, describeThrown, ErrorReporter, MAX_BATCH, type ErrorEventPayload } from "../src/errorReporter";
import { SeaproofError } from "../src/errors";

const event = (message: string, extra: Partial<ErrorEventPayload> = {}): ErrorEventPayload => ({
  id: crypto.randomUUID(),
  occurredAt: new Date().toISOString(),
  type: "Error",
  message,
  handled: false,
  sessionId: "s1",
  context: {},
  breadcrumbs: [],
  ...extra,
});

afterEach(() => vi.useRealTimers());

describe("ErrorReporter", () => {
  it("sends in batches of at most twenty", async () => {
    const batches: number[] = [];
    const reporter = new ErrorReporter({ enabled: () => true, delayMs: 0, send: async (events) => void batches.push(events.length) });
    for (let i = 0; i < 25; i++) reporter.add(event(`e${i}`));
    await vi.waitFor(() => expect(batches).toEqual([MAX_BATCH, 5]));
  });

  it("sends the same problem at most ten times per page load", async () => {
    const sent: ErrorEventPayload[] = [];
    const reporter = new ErrorReporter({ enabled: () => true, delayMs: 0, send: async (events) => void sent.push(...events) });
    for (let i = 0; i < 15; i++) reporter.add(event("same"));
    await vi.waitFor(() => expect(sent).toHaveLength(10));
  });

  it("holds events until the environment is known, and forgets them in production", () => {
    let enabled: boolean | undefined;
    const send = vi.fn(async () => {});
    const reporter = new ErrorReporter({ enabled: () => enabled, delayMs: 0, send });
    reporter.add(event("early"));
    expect(reporter.size).toBe(1);
    enabled = false;
    reporter.decided();
    expect(reporter.size).toBe(0);
    reporter.add(event("late"));
    expect(reporter.size).toBe(0);
    expect(send).not.toHaveBeenCalled();
  });

  it("retries a failed batch and drops one the API refused", async () => {
    vi.useFakeTimers();
    const send = vi.fn().mockRejectedValueOnce(new TypeError("offline")).mockResolvedValue(undefined);
    const reporter = new ErrorReporter({ enabled: () => true, delayMs: 0, send });
    reporter.add(event("a"));
    await vi.advanceTimersByTimeAsync(0);
    expect(reporter.size).toBe(1);
    await vi.advanceTimersByTimeAsync(5000);
    expect(send).toHaveBeenCalledTimes(2);
    expect(reporter.size).toBe(0);

    send.mockReset().mockRejectedValue(new SeaproofError(400, "errors.batch_invalid", "Bad"));
    reporter.add(event("b"));
    await vi.advanceTimersByTimeAsync(0);
    expect(send).toHaveBeenCalledTimes(1);
    expect(reporter.size).toBe(0);
  });
});

describe("describeThrown", () => {
  it("names errors and thrown values", () => {
    expect(describeThrown(new TypeError("bad"))).toMatchObject({ type: "TypeError", message: "bad" });
    expect(describeThrown("text")).toEqual({ type: "Error", message: "text" });
    expect(describeThrown({ code: 1 })).toEqual({ type: "Error", message: '{"code":1}' });
  });
});

describe("breadcrumbsFrom", () => {
  it("leaves out the error's own entry and marks failed requests", () => {
    const crumbs = breadcrumbsFrom(
      [
        { t: "2026-11-20T12:00:00.000Z", kind: "console", message: "hi", level: "warn" },
        { t: "2026-11-20T12:00:01.000Z", kind: "network", message: "GET /api → 503", status: 503 },
        { t: "2026-11-20T12:00:02.000Z", kind: "error", message: "boom" },
      ],
      "boom",
    );
    expect(crumbs).toEqual([
      { at: "2026-11-20T12:00:00.000Z", kind: "console", message: "hi", level: "warn" },
      { at: "2026-11-20T12:00:01.000Z", kind: "network", message: "GET /api → 503", level: "error" },
    ]);
  });
});
