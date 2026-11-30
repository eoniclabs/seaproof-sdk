import type { DiagnosticEntry } from "./diagnostics";
import { SeaproofError } from "./errors";
import type { FeedbackContext } from "./types";

/** One error as `POST /api/v1/sdk/errors` takes it (docs/error-tracking.md). */
export interface ErrorEventPayload {
  /** Made here, so a batch sent again is stored once. */
  id: string;
  occurredAt: string;
  type: string;
  message: string;
  stack?: string;
  handled: boolean;
  sessionId: string;
  fingerprint?: string;
  context: FeedbackContext;
  breadcrumbs: Breadcrumb[];
}

/** What happened just before the error: console lines, requests and the app's own log lines. */
export interface Breadcrumb {
  at: string;
  kind: string;
  message: string;
  level?: string;
}

export interface ErrorReporterOptions {
  /** Sends one batch; rejects when it did not arrive. */
  send: (events: ErrorEventPayload[], keepalive: boolean) => Promise<void>;
  /** True to send, false never, undefined while the environment is not known yet: events wait. */
  enabled: () => boolean | undefined;
  /** How long to gather events before sending them together. */
  delayMs?: number;
}

/** The API takes at most this many events in one request. */
export const MAX_BATCH = 20;
/** Events waiting to be sent; the oldest give way. */
const MAX_PENDING = 50;
/** Per page load, so a loop of errors cannot use up the plan's quota. */
const MAX_PER_PAGE = 100;
const MAX_PER_PROBLEM = 10;
const MAX_ATTEMPTS = 4;
const MAX_BREADCRUMBS = 30;

/**
 * Gathers errors and sends them in batches to the Errors page. Nothing is sent until `enabled()`
 * says so; failures are retried a few times with growing pauses, then dropped.
 */
export class ErrorReporter {
  private pending: ErrorEventPayload[] = [];
  private readonly perProblem = new Map<string, number>();
  private total = 0;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private sending = false;
  private attempts = 0;

  constructor(private readonly options: ErrorReporterOptions) {}

  /** Events waiting, for tests and `flush`. */
  get size(): number {
    return this.pending.length;
  }

  add(event: ErrorEventPayload): void {
    if (this.options.enabled() === false) return;
    const key = event.fingerprint ?? `${event.type}|${event.message}|${firstFrame(event.stack)}`;
    const seen = this.perProblem.get(key) ?? 0;
    if (this.total >= MAX_PER_PAGE || seen >= MAX_PER_PROBLEM) return;
    this.perProblem.set(key, seen + 1);
    this.total++;
    this.pending.push(event);
    if (this.pending.length > MAX_PENDING) this.pending.splice(0, this.pending.length - MAX_PENDING);
    this.schedule(this.options.delayMs ?? 1000);
  }

  /** Call when the environment becomes known: sends what waited, or forgets it. */
  decided(): void {
    if (this.options.enabled() === false) this.pending = [];
    else this.schedule(0);
  }

  /** Sends what is waiting now. With `keepalive` the request outlives the page, for `pagehide`. */
  async flush(keepalive = false): Promise<void> {
    if (this.timer !== undefined) clearTimeout(this.timer);
    this.timer = undefined;
    if (this.sending || this.options.enabled() !== true || this.pending.length === 0) return;
    const batch = this.pending.splice(0, MAX_BATCH);
    this.sending = true;
    try {
      await this.options.send(batch, keepalive);
      this.attempts = 0;
    } catch (error) {
      // A request the API refused (other than too many) will not get better by sending it again.
      const retry = !(error instanceof SeaproofError) || error.status === 429 || error.status >= 500;
      if (retry && ++this.attempts < MAX_ATTEMPTS) {
        this.pending.unshift(...batch);
        this.sending = false;
        this.schedule(2000 * 2 ** this.attempts);
        return;
      }
      this.attempts = 0;
    } finally {
      this.sending = false;
    }
    if (this.pending.length > 0) this.schedule(0);
  }

  dispose(): void {
    if (this.timer !== undefined) clearTimeout(this.timer);
    this.timer = undefined;
    this.pending = [];
  }

  private schedule(delayMs: number): void {
    if (this.options.enabled() !== true || this.timer !== undefined) return;
    this.timer = setTimeout(() => {
      this.timer = undefined;
      void this.flush();
    }, delayMs);
  }
}

function firstFrame(stack: string | undefined): string {
  return stack?.split("\n").find((line) => /^\s*at |@/.test(line))?.trim() ?? "";
}

/** The error's type and message: an Error's name and message, or the thrown value in words. */
export function describeThrown(error: unknown, fallbackMessage?: string): { type: string; message: string; stack?: string } {
  if (error instanceof Error) {
    return { type: error.name || error.constructor?.name || "Error", message: error.message || fallbackMessage || "", stack: error.stack };
  }
  if (typeof error === "string") return { type: "Error", message: error };
  let message = fallbackMessage ?? "";
  try {
    message = fallbackMessage ?? JSON.stringify(error) ?? String(error);
  } catch {
    message = String(error);
  }
  return { type: "Error", message };
}

/** The last diagnostics before the error, as breadcrumbs; the error's own entry is left out. */
export function breadcrumbsFrom(entries: readonly DiagnosticEntry[], message: string): Breadcrumb[] {
  const list = [...entries];
  const last = list.at(-1);
  if (last?.kind === "error" && message.includes(last.message)) list.pop();
  return list.slice(-MAX_BREADCRUMBS).map((e) => {
    const level = typeof e.level === "string" ? e.level : e.kind === "network" && (typeof e.error === "string" || (typeof e.status === "number" && e.status >= 500)) ? "error" : undefined;
    return { at: e.t, kind: e.kind, message: e.message, ...(level ? { level } : {}) };
  });
}
