import { browserContext, mergeContext } from "./context";
import { Diagnostics, installCapture } from "./diagnostics";
import { breadcrumbsFrom, describeThrown, ErrorReporter, type ErrorEventPayload } from "./errorReporter";
import { describeError, SeaproofError } from "./errors";
import { canFastTrackType } from "./fastTrack";
import { defaultStorage, ReporterIdentity } from "./reporter";
import type {
  AssistSettings,
  AttachmentInput,
  CaptureExceptionOptions,
  ConversationMessage,
  EnvironmentMode,
  FeedbackInput,
  OwnFeedback,
  OwnFeedbackDetail,
  PublicIdea,
  Reporter,
  ReviewResult,
  SeaproofBranding,
  SeaproofLauncherSettings,
  SeaproofOptions,
  SeaproofProject,
  SubmittedFeedback,
  Suggestion,
  Tester,
} from "./types";

const DEFAULT_ENDPOINT = "https://api.seaproof.io";
const TESTER_SESSION = "seaproof.tester-session";

interface UploadInstruction {
  attachmentId: string;
  method: string;
  url: string;
  headers: Record<string, string>;
}

interface SubmitResponse {
  id: string;
  number: number;
  uploads: UploadInstruction[];
}

export interface SeaproofClient {
  /**
   * Sends feedback. Attachments go straight to storage with presigned URLs; the call resolves
   * when the feedback and all its files are stored.
   */
  submit(feedback: FeedbackInput, options?: { automatic?: boolean }): Promise<SubmittedFeedback>;
  /** Fetches the project and environment of the key. Called by `start()`. */
  whoAmI(): Promise<SeaproofProject>;
  /** Fetches the environment in the background. Failures leave the client in production mode. */
  start(): Promise<void>;
  /** The mode of the key's environment, once known: `test` or `production`. */
  readonly environment: EnvironmentMode | undefined;
  /** The team's name for the key's environment, such as `UAT`, once known. */
  readonly environmentName: string | undefined;
  /** Tester or production, with `auto` resolved. */
  readonly isTesterMode: boolean;
  /** The project's colour and logo from the admin, once known; undefined with `branding: false`. */
  readonly branding: SeaproofBranding | undefined;
  /** The project's built-in button settings, once known. */
  readonly launcher?: SeaproofLauncherSettings | null | undefined;
  /**
   * Whether the widget shows "Powered by Seaproof". The organization's plan decides it on the
   * server; false until the project is known, so a plan without it never sees it flash.
   */
  readonly showPoweredBy?: boolean;
  /**
   * Sets the signed-in user, or null on sign-out. Used for submissions without their own
   * reporter, and, with a `userHash`, to share conversations and votes across devices.
   */
  identify(reporter: Reporter | null): void;
  /** The project's logo, or undefined when it has none. */
  logo(): Promise<Blob | undefined>;
  /** Recent console output, requests and errors. */
  readonly diagnostics: Diagnostics;
  /** Adds a line to the diagnostics. */
  log(message: string): void;
  /**
   * Made when the page loads and sent with every report and error, so the Errors page links a
   * report to the errors that happened around it.
   */
  readonly sessionId: string;
  /**
   * Sends an error the app caught to the Errors page. Follows `reportErrors`: by default only from
   * keys in a test-mode environment.
   */
  captureException(error: unknown, options?: CaptureExceptionOptions): void;
  /** Called when the environment becomes known. Returns an unsubscribe function. */
  subscribe(listener: () => void): () => void;
  /** Feedback sent from this browser, with the team's replies counted. */
  myFeedback(): Promise<OwnFeedback[]>;
  /** One of them with the conversation. Marks its replies as read. */
  myFeedbackItem(id: string): Promise<OwnFeedbackDetail>;
  /** Answers the team on one of this browser's items. */
  sendMessage(feedbackId: string, body: string): Promise<ConversationMessage>;
  /**
   * Adds files to one of this browser's items after it was sent, such as a marked-up screenshot
   * or a recording made later in the conversation. Resolves when they are stored.
   */
  addAttachments(feedbackId: string, attachments: AttachmentInput[], messageId?: string): Promise<void>;
  /** The ideas the team published, most votes first. */
  ideas(): Promise<PublicIdea[]>;
  vote(ideaId: string): Promise<void>;
  unvote(ideaId: string): Promise<void>;
  /** A reply arrived that the user has not opened. */
  hasUnreadReply(item: OwnFeedback): boolean;
  /** What Seaproof Assist offers in this project. Everything off when it cannot be fetched. */
  assistSettings(): Promise<AssistSettings>;
  /** Known problems and public ideas like a draft, best first. Empty for short drafts. */
  suggest(text: string, type?: FeedbackInput["type"]): Promise<Suggestion[]>;
  /**
   * Asks what a draft is missing. Never throws: on any failure there are simply no questions.
   * Pass the same `conversationId` (from {@link newConversationId}) for every call about one
   * draft, so they count as one Assist conversation against the plan's monthly quota.
   */
  review(type: NonNullable<FeedbackInput["type"]>, description: string, conversationId?: string, feedbackId?: string): Promise<ReviewResult>;
  /** Records the question before showing it in the widget. */
  recordAssistQuestion?(feedbackId: string, receipt: string): Promise<boolean>;
  /** The signed-in tester, in test environments only; undefined when nobody is signed in. */
  readonly tester?: Tester | undefined;
  /**
   * Sends a six-digit sign-in code to a tester's e-mail address. Resolves the same whether or not
   * the address may sign in, so it never tells who is known. Test environments only.
   */
  requestTesterCode?(email: string): Promise<void>;
  /** Signs the tester in with the code; the session lasts 30 days in this browser. */
  signInTester?(email: string, code: string): Promise<Tester>;
  /** Ends the tester session in this browser. */
  signOutTester?(): Promise<void>;
  /** Stops capturing and restores console, fetch and XMLHttpRequest. */
  dispose(): void;
}

/** A new id for one draft's Assist conversation (a random UUID). */
export function newConversationId(): string {
  if (typeof crypto.randomUUID === "function") return crypto.randomUUID();
  // randomUUID needs a secure context; getRandomValues does not.
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6]! & 0x0f) | 0x40;
  bytes[8] = (bytes[8]! & 0x3f) | 0x80;
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export function createSeaproof(options: SeaproofOptions): SeaproofClient {
  if (!options.apiKey?.startsWith("sp_")) {
    throw new Error("Seaproof: apiKey must be a project API key starting with sp_.");
  }

  const endpoint = (options.endpoint ?? DEFAULT_ENDPOINT).replace(/\/+$/, "");
  // Bound before capture wraps window.fetch, so the SDK's own calls are never recorded.
  const doFetch = options.fetch ?? globalThis.fetch.bind(globalThis);
  const diagnostics = new Diagnostics();
  const listeners = new Set<() => void>();
  const sessionId = newConversationId();
  const storage = options.storage ?? defaultStorage();
  const identity = new ReporterIdentity(storage);
  let environment: EnvironmentMode | undefined;
  let environmentName: string | undefined;
  let branding: SeaproofBranding | undefined;
  let launcher: SeaproofLauncherSettings | null | undefined;
  let showPoweredBy = false;
  let reporter: Reporter | undefined = options.reporter;
  let tester: Tester | undefined;
  const testerToken = () => storage.getItem(TESTER_SESSION) || undefined;

  /** The verified user's headers; an id without a hash proves nothing, so it is not sent. */
  const userHeaders = (user: Reporter | undefined): Record<string, string> =>
    user?.externalId && user.userHash
      ? { "X-Seaproof-User": encodeURIComponent(user.externalId), "X-Seaproof-User-Hash": user.userHash }
      : {};

  async function api(path: string, body?: unknown, method = "POST", user = reporter, keepalive = false): Promise<Response> {
    const response = await doFetch(`${endpoint}${path}`, {
      method,
      ...(keepalive ? { keepalive } : {}),
      headers: {
        "Content-Type": "application/json",
        "X-Seaproof-Key": options.apiKey,
        "X-Seaproof-Reporter": identity.key,
        ...userHeaders(user),
        // The tester session means nothing to a production key; it is never sent there.
        ...(isTesterMode() && testerToken() ? { "X-Seaproof-Tester": testerToken()! } : {}),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    if (!response.ok) {
      throw await SeaproofError.fromResponse(response);
    }
    return response;
  }

  /** Puts each file at its presigned URL, then tells the API it is there. Matched by position, as the API returns them in order. */
  async function upload(feedbackId: string, uploads: UploadInstruction[], attachments: AttachmentInput[]): Promise<void> {
    await Promise.all(
      uploads.map(async (instruction, index) => {
        const file = attachments[index]!.file;
        const put = await doFetch(instruction.url, { method: instruction.method, headers: instruction.headers, body: file });
        if (!put.ok) {
          throw new SeaproofError(put.status, "storage.upload_failed", `Uploading attachment ${index + 1} failed.`);
        }
        await api(`/api/v1/sdk/feedback/${feedbackId}/attachments/${instruction.attachmentId}/uploaded`);
      }),
    );
  }

  const isTesterMode = () =>
    options.mode === "tester" || ((options.mode ?? "auto") === "auto" && environment === "test");

  /** Whether errors go to the Errors page: as set, else in tester mode; undefined until the environment is known. */
  const errorsEnabled = (): boolean | undefined => {
    const chosen = options.reportErrors ?? options.reportCrashes;
    if (chosen !== undefined) return chosen;
    if (options.mode === "tester") return true;
    if (options.mode === "production") return false;
    return environment === undefined ? undefined : environment === "test";
  };

  const errors = new ErrorReporter({
    enabled: errorsEnabled,
    send: async (events, keepalive) => {
      await api("/api/v1/sdk/errors", { events }, "POST", reporter, keepalive);
    },
  });

  function captureError(error: unknown, handled: boolean, capture: CaptureExceptionOptions = {}, fallbackMessage?: string) {
    if (errorsEnabled() === false) return;
    const thrown = describeThrown(error, fallbackMessage);
    const event: ErrorEventPayload = {
      id: newConversationId(),
      occurredAt: new Date().toISOString(),
      type: thrown.type,
      message: thrown.message,
      stack: thrown.stack,
      handled,
      sessionId,
      fingerprint: capture.fingerprint,
      context: mergeContext(
        browserContext(),
        options.appVersion ? { appVersion: options.appVersion } : undefined,
        options.commit ? { commit: options.commit } : undefined,
        options.context?.(),
        capture.context,
      ),
      // An uncaught error was just added to the diagnostics under the browser's message.
      breadcrumbs: breadcrumbsFrom(diagnostics.list(), fallbackMessage ?? thrown.message),
    };
    errors.add(event);
  }

  const client: SeaproofClient = {
    get environment() {
      return environment;
    },
    get environmentName() {
      return environmentName;
    },
    get isTesterMode() {
      return isTesterMode();
    },
    get branding() {
      return branding;
    },
    get launcher() {
      return launcher;
    },
    get tester() {
      return tester;
    },
    get showPoweredBy() {
      return showPoweredBy;
    },
    identify(next) {
      reporter = next ?? undefined;
    },
    diagnostics,
    sessionId,

    captureException(error, capture) {
      captureError(error, capture?.handled ?? true, capture);
    },

    async whoAmI() {
      return (await (await api("/api/v1/sdk/whoami", undefined, "GET")).json()) as SeaproofProject;
    },

    async start() {
      try {
        const project = await client.whoAmI();
        environment = modeOf(project);
        environmentName = project.environmentName;
        if (options.branding !== false) branding = project.branding;
        launcher = project.launcher;
        showPoweredBy = project.showPoweredBy === true;
        errors.decided();
        listeners.forEach((l) => l());
        if (isTesterMode() && testerToken()) await refreshTester();
      } catch (error) {
        console.warn(`Seaproof: could not fetch the project for the API key. ${describeError(error)}`);
      }
    },

    async logo() {
      if (!branding?.logo) return undefined;
      // The version in the URL lets the browser cache it until the admin changes it.
      return (await api(`/api/v1/sdk/branding/logo?v=${encodeURIComponent(branding.logo)}`, undefined, "GET")).blob();
    },

    log(message) {
      diagnostics.add("log", message);
    },

    subscribe(listener) {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },

    async submit(feedback, { automatic = false } = {}) {
      const attachments = [...(feedback.attachments ?? [])];
      if ((options.includeDiagnostics ?? isTesterMode()) || automatic) {
        if (!diagnostics.isEmpty) attachments.push({ kind: "log", file: diagnostics.toNdjson(), fileName: "diagnostics.ndjson" });
      }
      const context = mergeContext(
        browserContext(),
        options.appVersion ? { appVersion: options.appVersion } : undefined,
        options.commit ? { commit: options.commit } : undefined,
        options.context?.(),
        feedback.context,
        automatic ? { custom: { "seaproof.source": "crash" } } : undefined,
        { sessionId },
      );

      const sender = feedback.reporter ?? reporter;
      const response = await api(
        "/api/v1/sdk/feedback",
        {
          type: feedback.type,
          title: feedback.title,
          description: feedback.description,
          severity: feedback.severity,
          linkedTo: feedback.linkedTo,
          doItNow: feedback.doItNow && canFastTrackType(tester, feedback.type ?? "bug") ? true : undefined,
          reporter: withoutHash(sender),
          context,
          attachments: attachments.map(describeAttachment),
        },
        "POST",
        sender,
      );
      const submitted = (await response.json()) as SubmitResponse;

      await upload(submitted.id, submitted.uploads, attachments);
      return { id: submitted.id, number: submitted.number };
    },

    async myFeedback() {
      return (await (await api("/api/v1/sdk/me/feedback", undefined, "GET")).json()) as OwnFeedback[];
    },

    async myFeedbackItem(id) {
      const detail = (await (await api(`/api/v1/sdk/me/feedback/${encodeURIComponent(id)}`, undefined, "GET")).json()) as OwnFeedbackDetail;
      const lastReply = detail.messages.filter((m) => m.from === "team").at(-1);
      if (lastReply) identity.markSeen({ id, lastReplyAt: lastReply.createdAt });
      return detail;
    },

    async sendMessage(feedbackId, body) {
      return (await (await api(`/api/v1/sdk/me/feedback/${encodeURIComponent(feedbackId)}/messages`, { body })).json()) as ConversationMessage;
    },

    async addAttachments(feedbackId, files, messageId) {
      const response = await api(`/api/v1/sdk/me/feedback/${encodeURIComponent(feedbackId)}/attachments`, {
        attachments: files.map(describeAttachment),
        messageId,
      });
      const { uploads } = (await response.json()) as { uploads: UploadInstruction[] };
      await upload(feedbackId, uploads, files);
    },

    async ideas() {
      return (await (await api("/api/v1/sdk/ideas", undefined, "GET")).json()) as PublicIdea[];
    },

    async vote(ideaId) {
      await api(`/api/v1/sdk/ideas/${encodeURIComponent(ideaId)}/vote`, undefined, "PUT");
    },

    async unvote(ideaId) {
      await api(`/api/v1/sdk/ideas/${encodeURIComponent(ideaId)}/vote`, undefined, "DELETE");
    },

    hasUnreadReply(item) {
      return identity.isUnread(item);
    },

    async assistSettings() {
      try {
        return (await (await api("/api/v1/sdk/assist", undefined, "GET")).json()) as AssistSettings;
      } catch {
        return { suggestions: false, followUpQuestions: false };
      }
    },

    async suggest(text, type) {
      return (await (await api("/api/v1/sdk/assist/suggestions", { text, type })).json()) as Suggestion[];
    },

    async review(type, description, conversationId, feedbackId) {
      try {
        return (await (await api("/api/v1/sdk/assist/review", { type, description, conversationId, feedbackId })).json()) as ReviewResult;
      } catch {
        return { questions: [], limited: false };
      }
    },

    async recordAssistQuestion(feedbackId, receipt) {
      try {
        await api("/api/v1/sdk/assist/questions/shown", { feedbackId, receipt });
        return true;
      } catch {
        return false;
      }
    },

    async requestTesterCode(email) {
      await api("/api/v1/sdk/testers/code", { email });
    },

    async signInTester(email, code) {
      const session = (await (await api("/api/v1/sdk/testers/session", { email, code })).json()) as { token: string; tester: Tester };
      storage.setItem(TESTER_SESSION, session.token);
      tester = session.tester;
      listeners.forEach((l) => l());
      return session.tester;
    },

    async signOutTester() {
      try {
        if (testerToken()) await api("/api/v1/sdk/testers/session", undefined, "DELETE");
      } finally {
        storage.setItem(TESTER_SESSION, "");
        tester = undefined;
        listeners.forEach((l) => l());
      }
    },

    dispose() {
      void errors.flush(true);
      errors.dispose();
      uninstall();
      removePageHide();
      listeners.clear();
    },
  };

  /** Who the stored session belongs to; a session the API no longer knows is forgotten. */
  async function refreshTester() {
    try {
      tester = (await (await api("/api/v1/sdk/testers/me", undefined, "GET")).json()) as Tester;
    } catch (error) {
      if (error instanceof SeaproofError && error.status === 401) storage.setItem(TESTER_SESSION, "");
      tester = undefined;
    }
    listeners.forEach((l) => l());
  }

  // Errors still waiting when the page goes away are sent with a request that outlives it.
  const onPageHide = () => void errors.flush(true);
  if (typeof window !== "undefined") window.addEventListener("pagehide", onPageHide);
  const removePageHide = () => {
    if (typeof window !== "undefined") window.removeEventListener("pagehide", onPageHide);
  };

  const uninstall =
    options.diagnostics === false
      ? () => {}
      : installCapture(diagnostics, {
          ...options.diagnostics,
          ignoreUrl: (url) => url.startsWith(endpoint),
          onError: (error, message) => captureError(error, false, {}, message),
        });

  return client;
}

function describeAttachment(a: AttachmentInput) {
  return {
    kind: a.kind,
    fileName: a.fileName ?? (a.file instanceof File ? a.file.name : undefined),
    contentType: a.file.type,
    sizeBytes: a.file.size,
  };
}

/** The hash travels in a header only; it is not stored with the feedback. */
function withoutHash(reporter: Reporter | undefined): Omit<Reporter, "userHash"> | undefined {
  if (!reporter) return undefined;
  const { userHash: _, ...rest } = reporter;
  return rest;
}

/**
 * The mode from whoami: `mode` from current APIs, else `environment`, where APIs from before teams
 * named their environments also sent `staging` (a tester environment).
 */
export function modeOf(project: Pick<SeaproofProject, "environment" | "mode">): EnvironmentMode {
  const value: string = project.mode ?? project.environment;
  return value === "test" || value === "staging" ? "test" : "production";
}
