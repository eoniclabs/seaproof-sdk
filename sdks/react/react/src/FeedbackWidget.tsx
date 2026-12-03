import {
  canFastTrackType,
  canRecordScreen,
  captureScreenshotWithFrame,
  drawPins,
  newConversationId,
  pinLabel,
  pinMessage,
  ScreenRecorder,
  type AssistSettings,
  type AttachmentInput,
  type FeedbackType,
  type OwnFeedback,
  type Pin,
  type PublicIdea,
  type Reporter,
  type ScreenRecording,
  type ScreenshotFrame,
  type Suggestion,
} from "@seaproof/core";
import { useCallback, useEffect, useId, useLayoutEffect, useRef, useState, useSyncExternalStore, type CSSProperties, type FormEvent, type PointerEvent as ReactPointerEvent, type ReactNode } from "react";
import { Annotator } from "./Annotator";
import { SuggestionList } from "./AssistViews";
import { FeedbackLauncher } from "./FeedbackLauncher";
import { ArrowUpIcon, CloseIcon, GripIcon, PenIcon, PinIcon, PlusIcon, ScreensIcon, SeaproofMark, SparkleIcon, StopIcon, typeIcons, VideoIcon } from "./icons";
import { IdeasView } from "./IdeasView";
import { MyFeedbackView } from "./MyFeedbackView";
import { PinLayer } from "./PinLayer";
import { quickReplyLabels, script, type AssistantTurn, type QuickReply } from "./script";
import { isPageScroll, pageScroll, scrollByWheel, TouchScroll } from "./scrollThrough";
import { useSeaproof } from "./SeaproofProvider";
import { TesterSignIn } from "./TesterSignIn";
import { css } from "./styles";

export interface FeedbackWidgetProps {
  /** Text on the floating button. Overrides the project setting. */
  label?: string;
  /**
   * Show the floating button. `"auto"` (default) shows it to testers only; in production,
   * open the widget from your own button with `useSeaproof().open()`.
   */
  launcher?: boolean | "auto";
  /** The signed-in user, if your app has one. Add a `userHash` from your backend to share their conversations across devices. */
  reporter?: Reporter;
  /**
   * Defaults to capturing the page when the widget opens. Pass a function to capture something
   * else, or `false` to never offer it.
   */
  screenshot?: (() => Promise<Blob>) | false;
  /** Called when the report is saved, which happens with the user's first message. */
  onSubmitted?: (result: { id: string; number: number }) => void;
  /**
   * The tabs to offer. "mine" (the user's own feedback and the team's replies) and "ideas" (the
   * idea board) appear only when there is something to show. Default: all three.
   */
  views?: WidgetView[];
  /**
   * Offer to record the screen. Default: testers only, in browsers that can. The recording shows
   * the whole shared surface; `data-seaproof-mask` only applies to screenshots.
   */
  recording?: boolean;
  /** Light, dark, or follow the system. Default: light. */
  colorScheme?: "light" | "dark" | "auto";
}

export type WidgetView = "send" | "mine" | "ideas";

const viewLabels: Record<WidgetView, string> = { send: "Send", mine: "Your feedback", ideas: "Ideas" };

const typeLabels: Record<FeedbackType, string> = { bug: "Something is wrong", idea: "Idea", feedback: "Feedback", question: "Question" };

/** Testers mostly report problems; people in production mostly suggest and comment. */
const typeOrder = { tester: ["bug", "idea", "feedback", "question"], production: ["idea", "feedback", "bug", "question"] } satisfies Record<
  string,
  FeedbackType[]
>;

const prompts: Record<FeedbackType, { label: string; placeholder: string }> = {
  bug: { label: "What happened?", placeholder: "What did you do, and what happened?" },
  idea: { label: "What would you like?", placeholder: "Describe your idea…" },
  feedback: { label: "What do you think?", placeholder: "Tell us what you think…" },
  question: { label: "What do you want to know?", placeholder: "Ask anything about the app…" },
};

/** Wait this long after the last keystroke before looking for similar reports. */
const SUGGEST_DELAY_MS = 600;
const MIN_SUGGEST_LENGTH = 10;
/** Seaproof Assist asks at most this many questions per report. */
const MAX_QUESTIONS = 5;
/** Remembers that a tester has seen the pointing guide, in this browser. */
const POINTING_GUIDE_KEY = "seaproof:pointing-guide-seen";

/** One line in the conversation. Media lines show what was attached. */
type ChatItem =
  | { id: number; from: "assistant"; text: string; quickReplies: QuickReply[] }
  | { id: number; from: "you"; text: string }
  | { id: number; from: "you"; pin: number; text: string; note: string | null }
  | { id: number; from: "you"; media: "image" | "video"; url: string; label: string };

type Saved = { id: string; number: number };
type Shot = { file: Blob; url: string; hidden: number; marked: boolean };
type Point = { x: number; y: number };
/**
 * A pin and the screen it was placed on. Its coordinates are the window's when the page was
 * scrolled to `scroll`, so it moves along when the page scrolls.
 */
type PlacedPin = Pin & { screen: number; scroll: Point };
/** The screenshot a screen's pins are drawn on, how many pins it already shows, and the page's scroll when it was taken. */
type Base = { file: Blob; frame: ScreenshotFrame; screen: number; drawn: number; scroll: Point };

export function FeedbackWidget({
  label,
  launcher = "auto",
  reporter,
  screenshot,
  onSubmitted,
  views = ["send", "mine", "ideas"],
  recording: allowRecording,
  colorScheme = "light",
}: FeedbackWidgetProps) {
  const { client, isTesterMode, isOpen, open, close } = useSeaproof();
  const showLauncher = launcher === "auto" ? isTesterMode : launcher;
  const [type, setType] = useState<FeedbackType>(isTesterMode ? "bug" : "feedback");
  const [draft, setDraft] = useState("");
  const [missingText, setMissingText] = useState(false);
  const [items, setItems] = useState<ChatItem[]>([]);
  const [saved, setSaved] = useState<Saved | null>(null);
  const activeReport = useRef<string | null>(null);
  const [finished, setFinished] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // The screenshot is taken when the widget opens, so it shows the page as the user saw it.
  const [shot, setShot] = useState<Shot | null>(null);
  const [shotRemoved, setShotRemoved] = useState(false);
  const [annotating, setAnnotating] = useState<Blob | null>(null);
  const [recording, setRecording] = useState<ScreenRecording | null>(null);
  const [isRecording, setIsRecording] = useState(false);
  const recorderRef = useRef<ScreenRecorder | null>(null);
  const [view, setView] = useState<WidgetView>("send");
  const [mine, setMine] = useState<OwnFeedback[]>([]);
  const [ideas, setIdeas] = useState<PublicIdea[]>([]);
  const [assist, setAssist] = useState<AssistSettings>({ suggestions: false, followUpQuestions: false });
  const [suggestions, setSuggestions] = useState<Suggestion[]>([]);
  const [voted, setVoted] = useState<ReadonlySet<string>>(new Set());
  const [questions, setQuestions] = useState<{ text: string; receipt?: string }[]>([]);
  // All Assist help for one report is one conversation against the plan's quota.
  const [conversationId, setConversationId] = useState(newConversationId);
  // Who is testing (ADR 0041): a person signed in with their own e-mail, whatever account the app uses.
  const tester = useSyncExternalStore(client.subscribe, () => client.tester, () => undefined);
  const [signingIn, setSigningIn] = useState(false);
  const [doItNow, setDoItNow] = useState(false);
  const offerDoItNow = isTesterMode && canFastTrackType(tester, type);
  // Pointing (ADR 0039): pins on the paused app, drawn into the screenshot.
  const [pointing, setPointing] = useState<string | null>(null);
  const [pins, setPins] = useState<PlacedPin[]>([]);
  // The screen the user points at. A new one starts when a panel of the app scrolls or the user
  // goes to another screen; then the next pin gets a screenshot of its own. Scrolling the page
  // only moves the pins along, because the screenshot holds the whole page.
  const [screenNo, setScreenNo] = useState(0);
  const [screenChanged, setScreenChanged] = useState(false);
  // Marked screenshots of earlier screens, sent with the first message.
  const [earlierShots, setEarlierShots] = useState<Shot[]>([]);
  // The conversation waits at the top while the user uses the app to get to another screen.
  const [away, setAway] = useState(false);
  const [noting, setNoting] = useState<number | null>(null);
  const [menuOpen, setMenuOpen] = useState(false);
  // Where the user dragged the conversation, from where it sits on `side`.
  const [moved, setMoved] = useState<{ side: "left" | "right"; dx: number; dy: number } | null>(null);
  const nextId = useRef(0);
  // Object URLs for the thumbnails in the conversation, freed when it starts over.
  const urls = useRef<string[]>([]);
  // The first screenshot stays at hand after it is sent, to mark it up later in the conversation.
  const firstShot = useRef<Blob | null>(null);
  // Where the screenshot sits in the window; unknown for a custom `screenshot` function.
  const frame = useRef<ScreenshotFrame | null>(null);
  // The image the pins are drawn on, and how many pins it already shows.
  const pinBase = useRef<Base | null>(null);
  // The screenshot of a new screen while it is taken.
  const baseLoading = useRef<{ screen: number; base: Promise<Base | null> } | null>(null);
  // The screen the pending screenshot shows, and the page's scroll when the first one was taken.
  const shotScreen = useRef(0);
  const openScroll = useRef<Point>({ x: 0, y: 0 });
  const stageRef = useRef<HTMLDivElement>(null);
  const [touch] = useState(() => new TouchScroll());
  const scroll = usePageScroll(isOpen, () => setScreenChanged(true));
  const offerRecording = (allowRecording ?? isTesterMode) && canRecordScreen();
  const offerScreenshot = screenshot !== false;
  const branding = useSyncExternalStore(
    client.subscribe,
    () => client.branding,
    () => undefined,
  );
  const launcherSettings = useSyncExternalStore(client.subscribe, () => client.launcher, () => undefined);
  // The organization's plan decides, on the server; nothing the app passes turns it off (ADR 0037).
  const showPoweredBy = useSyncExternalStore(client.subscribe, () => client.showPoweredBy === true, () => false);
  const logoUrl = useLogoUrl(branding?.logo ?? null, client.logo);
  // "Your feedback" and votes belong to this user; with a userHash, on every device.
  useEffect(() => {
    if (reporter) client.identify(reporter);
  }, [client, reporter]);
  const textareaRef = useRef<HTMLTextAreaElement>(null);
  const listRef = useRef<HTMLOListElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);
  const floatRef = useRef<HTMLFormElement>(null);
  const id = useId();
  const wantsMine = views.includes("mine");
  const wantsIdeas = views.includes("ideas");
  const scriptOptions = { isTesterMode, canPoint: true, canRecord: offerRecording };

  // Optional extras: a failure here must never get in the way of sending feedback.
  const loadExtras = useCallback(() => {
    if (wantsMine) client.myFeedback().then(setMine, () => setMine([]));
    if (wantsIdeas) client.ideas().then(setIdeas, () => setIdeas([]));
  }, [client, wantsMine, wantsIdeas]);

  useEffect(() => {
    if (isOpen) loadExtras();
  }, [isOpen, loadExtras]);

  useEffect(() => {
    if (isOpen) void client.assistSettings().then(setAssist);
  }, [isOpen, client]);

  // The app takes no taps while the widget is open, but it scrolls: the wheel goes through the veil
  // to what is under it. Touch drags are handled on the veil and the pointing surface.
  useEffect(() => {
    const stage = stageRef.current;
    if (!isOpen || annotating || !stage) return;
    const onWheel = (e: WheelEvent) => {
      if (e.target instanceof Element && e.target.closest(".seaproof-veil, .seaproof-pick")) scrollByWheel(e);
    };
    stage.addEventListener("wheel", onWheel, { passive: false });
    return () => {
      stage.removeEventListener("wheel", onWheel);
      touch.stopFlick();
    };
  }, [isOpen, annotating, touch]);

  // Opening the widget again, by any way, ends going to another screen.
  useEffect(() => {
    if (isOpen) setAway(false);
  }, [isOpen]);

  const toUrl = useCallback((blob: Blob) => {
    const url = URL.createObjectURL(blob);
    urls.current.push(url);
    return url;
  }, []);

  // Before the widget draws itself over the page: the widget is left out of its own screenshot anyway.
  useEffect(() => {
    if (!isOpen || saved || shot || shotRemoved || !offerScreenshot) return;
    let cancelled = false;
    openScroll.current = pageScroll();
    const capture = screenshot ? screenshot().then((file) => ({ file, frame: null })) : captureScreenshotWithFrame();
    capture.then(
      (result) => {
        if (cancelled) return;
        firstShot.current = result.file;
        frame.current = result.frame;
        setShot({ file: result.file, url: toUrl(result.file), hidden: 0, marked: false });
      },
      // Without a screenshot the report still goes out.
      () => {},
    );
    return () => {
      cancelled = true;
    };
  }, [isOpen, saved, shot, shotRemoved, offerScreenshot, screenshot, toUrl]);

  // Known problems and ideas like the first message, once the user pauses typing.
  const text = draft.trim();
  const suggestFor = !saved && assist.suggestions && type !== "question" && text.length >= MIN_SUGGEST_LENGTH ? text : "";
  useEffect(() => {
    if (!suggestFor) {
      setSuggestions([]);
      return;
    }
    let cancelled = false;
    const timer = setTimeout(() => {
      client.suggest(suggestFor, type).then(
        (found) => !cancelled && setSuggestions(found),
        () => !cancelled && setSuggestions([]),
      );
    }, SUGGEST_DELAY_MS);
    return () => {
      cancelled = true;
      clearTimeout(timer);
    };
  }, [client, suggestFor, type]);

  const available = views.filter((v) => v === "send" || (v === "mine" ? mine.length > 0 : ideas.length > 0));
  const unread = mine.some((m) => client.hasUnreadReply(m));

  const startOver = useCallback(() => {
    urls.current.forEach((u) => URL.revokeObjectURL(u));
    urls.current = [];
    firstShot.current = null;
    frame.current = null;
    pinBase.current = null;
    baseLoading.current = null;
    shotScreen.current = 0;
    activeReport.current = null;
    setItems([]);
    setSaved(null);
    setBusy(false);
    setFinished(false);
    setError(null);
    setShot(null);
    setShotRemoved(false);
    setRecording(null);
    setSuggestions([]);
    setQuestions([]);
    setPins([]);
    setScreenNo(0);
    setScreenChanged(false);
    setEarlierShots([]);
    setAway(false);
    setPointing(null);
    setNoting(null);
    setMoved(null);
    setConversationId(newConversationId());
    setDraft("");
    setMissingText(false);
    setType(isTesterMode ? "bug" : "feedback");
    setDoItNow(false);
    setView("send");
  }, [isTesterMode]);

  /** Closing ends the conversation once it is saved; a draft that was never sent stays. */
  const dismiss = useCallback(() => {
    setPointing(null);
    setMenuOpen(false);
    if (saved) startOver();
    close();
  }, [saved, startOver, close]);

  // Esc steps back one level: out of pointing, out of the menu, then closes the widget.
  // A layout effect, so the listener sees this render's state before anything can press Esc:
  // with a passive effect, Esc right after "saved" could still run the previous render's
  // dismiss and keep a saved conversation open.
  useLayoutEffect(() => {
    if (!isOpen || annotating) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== "Escape") return;
      if (noting !== null) void finishPin(null, null);
      else if (pointing) setPointing(null);
      else if (menuOpen) setMenuOpen(false);
      else dismiss();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  });

  useEffect(() => {
    if (isOpen && !annotating && view === "send" && !pointing && noting === null) textareaRef.current?.focus();
  }, [isOpen, annotating, view, pointing, noting]);

  // The plus menu closes when the user taps anywhere else.
  useEffect(() => {
    if (!menuOpen) return;
    const onDown = (e: PointerEvent) => {
      if (!menuRef.current?.contains(e.target as Node)) setMenuOpen(false);
    };
    document.addEventListener("pointerdown", onDown);
    return () => document.removeEventListener("pointerdown", onDown);
  }, [menuOpen]);

  useEffect(() => {
    const list = listRef.current;
    if (list) list.scrollTop = list.scrollHeight;
  }, [items, busy, pointing]);

  function say(turn: AssistantTurn) {
    setItems((all) => [...all, { id: nextId.current++, from: "assistant", ...turn }]);
  }

  function addYours(item: { text: string } | { pin: number; text: string; note: string | null } | { media: "image" | "video"; url: string; label: string }) {
    setItems((all) => [...all, { id: nextId.current++, from: "you", ...item }]);
  }

  function shotLabel(s: Shot): string {
    return s.hidden > 0 ? `Screenshot, marked up, ${s.hidden} ${s.hidden === 1 ? "area" : "areas"} hidden` : s.marked ? "Screenshot, marked up" : "Screenshot";
  }

  /** The attachments waiting in the composer, shown in the conversation as they go out. */
  function takePending(): AttachmentInput[] {
    const attachments: AttachmentInput[] = [];
    // One screenshot per screen that was pointed at, in order.
    const shots = [...earlierShots, ...(shot ? [shot] : [])];
    shots.forEach((s, index) => {
      const name = !s.marked ? "screenshot" : shots.length > 1 ? `screenshot-marked-${index + 1}` : "screenshot-marked";
      attachments.push({ kind: "screenshot", file: s.file, fileName: `${name}.png` });
      addYours({ media: "image", url: s.url, label: shotLabel(s) });
    });
    setEarlierShots([]);
    if (recording) {
      attachments.push({ kind: "recording", file: recording.file, fileName: recording.fileName });
      addYours({ media: "video", url: toUrl(recording.file), label: `Screen recording, ${formatDuration(recording.durationMs)}` });
    }
    setShot(null);
    setRecording(null);
    return attachments;
  }

  async function send(event?: FormEvent, linkedTo?: string) {
    event?.preventDefault();
    if (busy) return;
    setError(null);
    if (!saved) {
      // The button stays enabled so it can say what is missing instead of silently doing nothing.
      if (!text && !pinNotes(pins)) {
        setMissingText(true);
        textareaRef.current?.focus();
        return;
      }
      await saveReport(linkedTo);
    } else {
      if (!text && !shot && !recording) return;
      await addToReport(saved);
    }
  }

  /** The first message saves the report, with what is attached. Assist only adds to it after that. */
  async function saveReport(linkedTo?: string) {
    // Notes at the pins can say it all; then they are the description.
    const description = text || pinNotes(pins);
    const firstItem = nextId.current;
    if (text) addYours({ text: description });
    setDraft("");
    setBusy(true);
    const pendingShot = shot;
    const pendingEarlier = earlierShots;
    const pendingRecording = recording;
    const attachments = takePending();
    let result: Saved;
    try {
      result = await client.submit({ type, description, reporter, attachments, linkedTo, ...(offerDoItNow && doItNow ? { doItNow: true } : {}) });
    } catch (e) {
      // Nothing was saved: put it all back so the user can try again.
      setItems((all) => all.filter((i) => i.id < firstItem));
      setDraft(description);
      setShot(pendingShot);
      setEarlierShots(pendingEarlier);
      setRecording(pendingRecording);
      setError(e instanceof Error ? e.message : "Sending failed.");
      setBusy(false);
      return;
    }
    // Saved: nothing after this may undo the conversation, or a retry would send it twice.
    activeReport.current = result.id;
    setSaved(result);
    setSuggestions([]);
    try {
      // What the pins point at, as one message right after the description.
      if (pins.length) await client.sendMessage(result.id, pinMessage(pins));
      onSubmitted?.(result);
      // Assist reads what the pins point at too, so it can ask about the marked element.
      await followUp(result, pins.length ? `${description}\n\n${pinMessage(pins)}` : description, linkedTo);
    } catch (e) {
      console.warn("Seaproof: the report was saved, but the follow-up failed.", e);
      if (activeReport.current === result.id) say(script.saved(type, result.number, scriptOptions));
    } finally {
      if (activeReport.current === result.id) setBusy(false);
    }
  }

  async function followUp(result: Saved, description: string, linkedTo: string | undefined) {
    if (linkedTo) {
      say({ text: `Thanks! It is linked to the problem the team already knows about (#${result.number}). You will see updates under Your feedback.`, quickReplies: ["done"] });
      return;
    }
    if (assist.followUpQuestions) {
      const review = await client.review(type, description, conversationId, result.id);
      if (activeReport.current !== result.id) return;
      const [first, ...rest] = review.questions.slice(0, MAX_QUESTIONS).map((text, index) => ({
        text, receipt: review.questionReceipts?.[index],
      }));
      const recorded = first && await recordQuestion(result.id, first.receipt);
      if (activeReport.current !== result.id) return;
      if (first && recorded) {
        setQuestions(rest);
        say(script.question(type, result.number, first.text, true, scriptOptions));
        return;
      }
    }
    say(script.saved(type, result.number, scriptOptions));
  }

  async function recordQuestion(feedbackId: string, receipt?: string) {
    return !receipt || await client.recordAssistQuestion?.(feedbackId, receipt);
  }

  /** Later messages and files go to the saved report. */
  async function addToReport(report: Saved) {
    const message = text;
    if (message) addYours({ text: message });
    setDraft("");
    setBusy(true);
    const hadShot = !!shot;
    const attachments = takePending();
    try {
      const sent = message ? await client.sendMessage(report.id, message) : null;
      if (attachments.length) await client.addAttachments(report.id, attachments, sent?.id);
      if (activeReport.current !== report.id) return;
      const [next, ...rest] = questions;
      const recorded = message && next && await recordQuestion(report.id, next.receipt);
      if (activeReport.current !== report.id) return;
      if (next && recorded) {
        setQuestions(rest);
        say(script.question(type, report.number, next.text, false, scriptOptions));
      } else {
        if (message) setQuestions([]);
        say(script.added(report.number, message ? "message" : hadShot ? "screenshot" : "recording"));
      }
    } catch (e) {
      if (activeReport.current === report.id) setError(e instanceof Error ? `It could not be added: ${e.message}` : "It could not be added.");
    } finally {
      if (activeReport.current === report.id) setBusy(false);
    }
  }

  async function startMarking() {
    setMenuOpen(false);
    setError(null);
    let image = shot?.file ?? firstShot.current;
    if (!image && offerScreenshot) {
      try {
        const captured = screenshot ? { file: await screenshot(), frame: null } : await captureScreenshotWithFrame();
        image = captured.file;
        if (!frame.current) {
          frame.current = captured.frame;
          openScroll.current = pageScroll();
        }
      } catch {
        setError("The screenshot could not be taken.");
        return;
      }
    }
    if (image) setAnnotating(image);
  }

  function finishMarking(marked: Blob, hidden: number) {
    setAnnotating(null);
    setShotRemoved(false);
    // Later pins are drawn on top of the markup, which already shows the pins so far.
    if (pins.length && pinBase.current) pinBase.current = { ...pinBase.current, file: marked, drawn: pins.length };
    const next = { file: marked, url: toUrl(marked), hidden, marked: true };
    setShot(next);
    // Once the report is saved, a marked-up screenshot goes straight to it.
    if (saved) void sendAttachmentsNow(saved, [{ kind: "screenshot", file: marked, fileName: "screenshot-marked.png" }], next);
  }

  async function sendAttachmentsNow(report: Saved, attachments: AttachmentInput[], sentShot?: Shot) {
    setBusy(true);
    if (sentShot) {
      addYours({ media: "image", url: sentShot.url, label: shotLabel(sentShot) });
      setShot(null);
    }
    try {
      await client.addAttachments(report.id, attachments);
      say(script.added(report.number, sentShot ? "screenshot" : "recording"));
    } catch (e) {
      setError(e instanceof Error ? `It could not be added: ${e.message}` : "It could not be added.");
    } finally {
      setBusy(false);
    }
  }

  async function startRecording() {
    setMenuOpen(false);
    setError(null);
    const report = saved;
    const recorder = new ScreenRecorder({
      // Also runs when the user ends sharing in the browser or the time limit is reached.
      onStop: (result) => {
        recorderRef.current = null;
        setIsRecording(false);
        open();
        if (report) {
          addYours({ media: "video", url: toUrl(result.file), label: `Screen recording, ${formatDuration(result.durationMs)}` });
          void sendAttachmentsNow(report, [{ kind: "recording", file: result.file, fileName: result.fileName }]);
        } else {
          setRecording(result);
        }
      },
    });
    try {
      // Must run in the click handler: browsers only allow it after a user gesture.
      await recorder.start();
    } catch (e) {
      if (!(e instanceof DOMException && e.name === "NotAllowedError")) {
        setError(e instanceof Error ? e.message : "The screen could not be recorded.");
      }
      return;
    }
    recorderRef.current = recorder;
    setIsRecording(true);
    // Hidden, not ended: the conversation is waiting when the recording stops. Only recording lets the app run.
    close();
  }

  /** Pointing mode: the conversation steps aside and the next tap on the app places a pin. */
  function startPointing() {
    setMenuOpen(false);
    setError(null);
    setPointing(script.pointing(isTesterMode && !seenPointingGuide()));
  }

  /** A tap placed a pin: next, an optional note at the pin. */
  function pick(placed: Omit<Pin, "number">) {
    setPointing(null);
    let screen = screenNo;
    if (screenChanged) {
      // The app shows something the screenshot does not: this screen gets a screenshot of its own, taken now.
      screen = screenNo + 1;
      setScreenNo(screen);
      setScreenChanged(false);
      baseLoading.current = { screen, base: captureBase(screen) };
    }
    const pin: PlacedPin = { ...placed, number: pins.length + 1, note: null, screen, scroll: pageScroll() };
    setPins([...pins, pin]);
    setNoting(pin.number);
  }

  function captureBase(screen: number): Promise<Base | null> {
    // A custom screenshot cannot be lined up with the window, and a removed one stays removed.
    if (!offerScreenshot || screenshot || shotRemoved) return Promise.resolve(null);
    const scroll = pageScroll();
    return captureScreenshotWithFrame().then(
      ({ file, frame }) => ({ file, frame, screen, drawn: 0, scroll }),
      () => null,
    );
  }

  /** The note is written (or skipped): the pin joins the conversation, and once the report is saved, the report. */
  async function finishPin(note: string | null, notePosition: Point | null) {
    const number = noting;
    setNoting(null);
    if (number === null) return;
    const all = pins.map((p) => (p.number === number ? { ...p, note, notePosition } : p));
    const pin = all.find((p) => p.number === number)!;
    setPins(all);
    const where = pinLabel(pin.element) ?? "a spot on the screen";
    addYours({ pin: pin.number, text: where, note });
    const marked = await markScreenshot(all, pin.screen);
    if (!saved) {
      // Goes with the first message: the marked screenshot replaces the plain one.
      if (marked) showMarked(marked, pin.screen);
      say(script.pinned(where, null, !!note));
      return;
    }
    setBusy(true);
    try {
      const sent = await client.sendMessage(saved.id, pinMessage([pin]));
      if (marked) await client.addAttachments(saved.id, [{ kind: "screenshot", file: marked, fileName: "screenshot-marked.png" }], sent.id);
      if (activeReport.current === saved.id) say(script.pinned(where, saved.number, !!note));
    } catch (e) {
      if (activeReport.current === saved.id) setError(e instanceof Error ? `It could not be added: ${e.message}` : "It could not be added.");
    } finally {
      if (activeReport.current === saved.id) setBusy(false);
    }
  }

  /** The pending screenshot becomes the marked one; the one of an earlier screen stays if something is marked on it. */
  function showMarked(file: Blob, screen: number) {
    if (screen !== shotScreen.current) {
      shotScreen.current = screen;
      if (shot?.marked) setEarlierShots((all) => [...all, shot]);
    }
    setShot({ file, url: toUrl(file), hidden: 0, marked: true });
  }

  /** Notes can be moved until they are sent: before the report is saved, and not once drawn over by markup. */
  function canMoveNote(pin: PlacedPin): boolean {
    const base = pinBase.current;
    return !saved && (!base || (pin.screen === base.screen && pin.number > base.drawn));
  }

  async function moveNote(number: number, notePosition: Point) {
    const all = pins.map((p) => (p.number === number ? { ...p, notePosition } : p));
    setPins(all);
    const pin = all.find((p) => p.number === number)!;
    const marked = await markScreenshot(all, pin.screen);
    if (marked && !saved) showMarked(marked, pin.screen);
  }

  /** The screenshot of `screen` with its pins drawn in, or null when there is none to draw on (pins then go as text only). */
  async function markScreenshot(all: PlacedPin[], screen: number): Promise<Blob | null> {
    if (shotRemoved) return null;
    let base = pinBase.current?.screen === screen ? pinBase.current : null;
    if (!base) {
      if (screen > 0) {
        base = baseLoading.current?.screen === screen ? await baseLoading.current.base : null;
      } else {
        const file = (!saved && shot?.file) || firstShot.current;
        base = file && frame.current ? { file, frame: frame.current, screen: 0, drawn: 0, scroll: openScroll.current } : null;
      }
      if (!base) return null;
      pinBase.current = base;
    }
    const { file, drawn, frame: at, scroll: taken } = base;
    // Pins placed after the page scrolled are moved to where they were when the screenshot was taken.
    const here = all.filter((p) => p.screen === screen && p.number > drawn).map((p) => shiftPin(p, p.scroll.x - taken.x, p.scroll.y - taken.y));
    try {
      return await drawPins(file, here, at);
    } catch (e) {
      console.warn("Seaproof: the pins could not be drawn on the screenshot.", e);
      return null;
    }
  }

  /** Before the report is saved, pins can be taken back. */
  function removePins() {
    const base = pinBase.current;
    setPins([]);
    setEarlierShots([]);
    pinBase.current = null;
    baseLoading.current = null;
    if (screenNo === 0) {
      if (base && shot) setShot({ file: base.file, url: toUrl(base.file), hidden: 0, marked: false });
      return;
    }
    // Back to the screenshot from when the widget opened, though the app may show another screen by now.
    const first = firstShot.current;
    if (shot && first) setShot({ file: first, url: toUrl(first), hidden: 0, marked: false });
    shotScreen.current = 0;
    setScreenNo(0);
    setScreenChanged(true);
  }

  /** The conversation waits at the top while the user goes to another screen of the app. */
  function goToAnotherScreen() {
    setMenuOpen(false);
    setPointing(null);
    setScreenChanged(true);
    setAway(true);
    close();
  }

  function comeBack(point: boolean) {
    setAway(false);
    open();
    if (point) startPointing();
  }

  /** Drags the conversation by its grip, kept inside the window. */
  function startMovingFloat(e: ReactPointerEvent<HTMLButtonElement>) {
    const box = floatRef.current;
    if (!box) return;
    e.preventDefault();
    const grip = e.currentTarget;
    grip.setPointerCapture?.(e.pointerId);
    const from = moved ?? { side, dx: 0, dy: 0 };
    const rect = box.getBoundingClientRect();
    const start = { x: e.clientX, y: e.clientY };
    const move = (ev: PointerEvent) => {
      const dx = clamp(ev.clientX - start.x, -rect.left, window.innerWidth - rect.right);
      const dy = clamp(ev.clientY - start.y, -rect.top, window.innerHeight - rect.bottom);
      setMoved({ side: from.side, dx: from.dx + dx, dy: from.dy + dy });
    };
    const up = () => {
      grip.removeEventListener("pointermove", move);
      grip.removeEventListener("pointerup", up);
      grip.removeEventListener("pointercancel", up);
    };
    grip.addEventListener("pointermove", move);
    grip.addEventListener("pointerup", up);
    grip.addEventListener("pointercancel", up);
  }

  function onQuickReply(reply: QuickReply) {
    if (reply === "point" || reply === "pointAgain") startPointing();
    else if (reply === "record") void startRecording();
    else setFinished(true);
  }

  function suggestIdea() {
    setType("idea");
    setView("send");
  }

  async function toggleVote(idea: Suggestion) {
    const voting = !voted.has(idea.id);
    const next = new Set(voted);
    if (voting) next.add(idea.id);
    else next.delete(idea.id);
    setVoted(next);
    try {
      await (voting ? client.vote(idea.id) : client.unvote(idea.id));
    } catch {
      setVoted(voted);
    }
  }

  const prompt = prompts[type];
  const greeting = script.greeting(scriptOptions);
  const lastAssistant = [...items].reverse().find((i) => i.from === "assistant");
  const showTabs = available.length > 1 && !(finished && saved);
  // The pins of the screen the user points at, where they are now that the page may have scrolled.
  const shown = screenChanged ? [] : pins.filter((p) => p.screen === screenNo).map((p) => shiftPin(p, p.scroll.x - scroll.x, p.scroll.y - scroll.y));
  const notingPin = pins.find((p) => p.number === noting);
  // From where a note is on the window now, to where it was when its pin was placed.
  const toPinTime = (pin: PlacedPin, at: Point): Point => ({ x: at.x + scroll.x - pin.scroll.x, y: at.y + scroll.y - pin.scroll.y });
  // The conversation moves to the other side when the last pin is on the right half.
  const lastPin = shown[shown.length - 1];
  const autoSide = lastPin && typeof window !== "undefined" && lastPin.x > window.innerWidth * 0.55 ? "left" : "right";
  // Once the user moved it, the conversation stays where they put it.
  const side = moved?.side ?? autoSide;

  return (
    <div
      className="seaproof-root"
      data-seaproof-ignore=""
      data-seaproof-theme={colorScheme}
      style={brandStyle(branding?.primaryColor ?? null)}
    >
      <style>{css}</style>
      {isRecording && <RecordingBar recorder={recorderRef.current} onStop={() => void recorderRef.current?.stop()} />}
      {away && !isOpen && <AwayBar onPoint={() => comeBack(true)} onBack={() => comeBack(false)} />}
      {showLauncher && !isOpen && !isRecording && !away && (
        <FeedbackLauncher label={label} config={launcherSettings} tester={isTesterMode} unread={unread} onOpen={open} />
      )}
      {isOpen && annotating && (
        <Annotator image={annotating} isTesterMode={isTesterMode} onDone={finishMarking} onCancel={() => setAnnotating(null)} />
      )}
      {isOpen && !annotating && (
        <div
          ref={stageRef}
          className="seaproof-stage"
          role="dialog"
          aria-modal="true"
          aria-labelledby={`${id}-title`}
          data-pointing={pointing || noting !== null ? "" : undefined}
        >
          {/* Catches every tap, so nothing in the app is pressed by mistake while reporting. A drag still scrolls the app. */}
          <div
            className="seaproof-veil"
            onPointerDown={(e) => {
              e.currentTarget.setPointerCapture?.(e.pointerId);
              touch.down(e.nativeEvent);
            }}
            onPointerMove={(e) => touch.move(e.nativeEvent)}
            onPointerUp={(e) => touch.up(e.nativeEvent)}
            onPointerCancel={() => touch.cancel()}
          />
          <PinLayer
            pins={shown}
            active={!!pointing}
            noting={notingPin ? shiftPin(notingPin, notingPin.scroll.x - scroll.x, notingPin.scroll.y - scroll.y) : null}
            canMove={(pin) => canMoveNote(pins.find((p) => p.number === pin.number)!)}
            onPick={pick}
            onNote={(note, position) => void finishPin(note, position && notingPin ? toPinTime(notingPin, position) : null)}
            onMoveNote={(pin, position) => void moveNote(pin.number, toPinTime(pins.find((p) => p.number === pin.number)!, position))}
          />
          <div className="seaproof-topbar">
            <div className="seaproof-topbar-start">
              {/* Only real buttons are pills: the tabs here and Close. The heading and the test mode tag are a flat label. */}
              {showTabs && (
                <div className="seaproof-pill seaproof-brand">
                  {logoUrl && <img className="seaproof-logo" src={logoUrl} alt="" />}
                  <h2 id={`${id}-title`} className="seaproof-visually-hidden">
                    Send feedback
                  </h2>
                  <div className="seaproof-tabs" role="tablist" aria-label="Feedback">
                    {available.map((v) => (
                      <button key={v} type="button" role="tab" aria-selected={view === v} onClick={() => setView(v)}>
                        {viewLabels[v]}
                        {v === "mine" && unread && <span className="seaproof-dot" role="img" aria-label="New reply" />}
                      </button>
                    ))}
                  </div>
                </div>
              )}
              {(!showTabs || isTesterMode) && (
                <div className="seaproof-header">
                  {!showTabs && (
                    <div className="seaproof-header-title">
                      {logoUrl && <img className="seaproof-logo" src={logoUrl} alt="" />}
                      <h2 id={`${id}-title`} className="seaproof-title">
                        Send feedback
                      </h2>
                    </div>
                  )}
                  {isTesterMode && (
                    <div className="seaproof-test-strip">
                      <span className="seaproof-test-tag">
                        <span className="seaproof-dot" aria-hidden="true" />
                        <span className="seaproof-test-strip-mode">Test mode</span>
                        {client.environmentName && <span className="seaproof-test-strip-env">{client.environmentName}</span>}
                      </span>
                      {client.requestTesterCode &&
                        (tester ? (
                          <span className="seaproof-test-strip-tester">
                            <span title={tester.email}>
                              {tester.name ?? tester.email} · {tester.group}
                            </span>
                            <button type="button" className="seaproof-strip-button" onClick={() => void client.signOutTester?.()}>
                              Sign out
                            </button>
                          </span>
                        ) : (
                          !signingIn &&
                          !(finished && saved) && (
                            <button type="button" className="seaproof-strip-button" onClick={() => setSigningIn(true)}>
                              Sign in as tester
                            </button>
                          )
                        ))}
                    </div>
                  )}
                </div>
              )}
            </div>
            {!(finished && saved) && (
              <button type="button" className="seaproof-pill seaproof-close" aria-label="Close" onClick={dismiss}>
                <CloseIcon size={16} />
                <span aria-hidden="true">Close</span>
                <kbd className="seaproof-kbd" aria-hidden="true">
                  Esc
                </kbd>
              </button>
            )}
          </div>
          {finished && saved ? (
            <div className="seaproof-panel seaproof-sheet seaproof-sent" data-side={side}>
              <div className="seaproof-mark-wrap">
                <SeaproofMark />
              </div>
              <h3 className="seaproof-sent-title">Thanks!</h3>
              <p>{type === "question" ? "The team answers under Your feedback." : "Your feedback is with the team."}</p>
              <span className="seaproof-ref">#{saved.number}</span>
              <div className="seaproof-sent-actions">
                <button type="button" className="seaproof-button seaproof-primary" onClick={dismiss}>
                  Close
                </button>
                <button type="button" className="seaproof-link" style={{ justifyContent: "center" }} onClick={startOver}>
                  Send something else
                </button>
              </div>
              {showPoweredBy && <PoweredBy />}
            </div>
          ) : isTesterMode && signingIn ? (
            <div className="seaproof-panel seaproof-sheet" data-side={side}>
              <TesterSignIn client={client} onDone={() => setSigningIn(false)} />
              {showPoweredBy && <PoweredBy />}
            </div>
          ) : view === "mine" ? (
            <div className="seaproof-panel seaproof-sheet" data-side={side}>
              <MyFeedbackView items={mine} onChanged={loadExtras} />
              {showPoweredBy && <PoweredBy />}
            </div>
          ) : view === "ideas" ? (
            <div className="seaproof-panel seaproof-sheet" data-side={side}>
              <IdeasView ideas={ideas} onSuggest={suggestIdea} />
              {showPoweredBy && <PoweredBy />}
            </div>
          ) : (
            <form
              ref={floatRef}
              className="seaproof-float seaproof-chat"
              data-side={side}
              data-moved={moved ? "" : undefined}
              style={moved ? { translate: `${moved.dx}px ${moved.dy}px` } : undefined}
              onSubmit={(e) => void send(e)}
              noValidate
            >
              <button
                type="button"
                className="seaproof-float-grip"
                aria-label="Move the conversation"
                title="Drag to move. Double-click to put it back."
                onPointerDown={startMovingFloat}
                onDoubleClick={() => setMoved(null)}
              >
                <GripIcon />
              </button>
              <ol ref={listRef} className="seaproof-conversation" aria-live="polite" aria-label="Conversation">
                <AssistantLine text={greeting.text} />
                {!saved && (
                  <li className="seaproof-chat-types">
                    <fieldset className="seaproof-chips" role="radiogroup" aria-label="Type">
                      {typeOrder[isTesterMode ? "tester" : "production"].map((t) => (
                        <label key={t} className="seaproof-chip" data-type={t}>
                          <input type="radio" name={`${id}-type`} value={t} checked={type === t} disabled={busy} onChange={() => setType(t)} />
                          {typeIcons[t]()}
                          {typeLabels[t]}
                        </label>
                      ))}
                    </fieldset>
                    {offerDoItNow && (
                      <label className="seaproof-do-it-now">
                        <input type="checkbox" checked={doItNow} disabled={busy} onChange={(e) => setDoItNow(e.target.checked)} />
                        <span>
                          <strong>Do it now</strong>
                          <span className="seaproof-note">Skip triage for a small, clear change. The team's rules decide where it goes.</span>
                        </span>
                      </label>
                    )}
                  </li>
                )}
                {items.map((item) =>
                  item.from === "assistant" ? (
                    <AssistantLine key={item.id} text={item.text}>
                      {item === lastAssistant && !busy && !pointing && item.quickReplies.length > 0 && (
                        <span className="seaproof-quick-replies">
                          {item.quickReplies.map((r) => (
                            <button
                              key={r}
                              type="button"
                              className={r === "done" ? "seaproof-quick seaproof-quick-done" : r === "point" ? "seaproof-quick seaproof-quick-point" : "seaproof-quick"}
                              onClick={() => onQuickReply(r)}
                            >
                              {r === "point" || r === "pointAgain" ? <PinIcon size={16} /> : r === "record" ? <VideoIcon size={16} /> : null}
                              {quickReplyLabels[r]}
                            </button>
                          ))}
                        </span>
                      )}
                    </AssistantLine>
                  ) : "media" in item ? (
                    <li key={item.id} className="seaproof-message seaproof-from-you seaproof-media">
                      {item.media === "image" ? <img src={item.url} alt="" /> : <video src={item.url} controls muted aria-label={item.label} />}
                      <span className="seaproof-media-label">{item.label}</span>
                    </li>
                  ) : "pin" in item ? (
                    <li key={item.id} className="seaproof-message seaproof-from-you">
                      <span className="seaproof-bubble seaproof-pin-line">
                        <span className="seaproof-pin seaproof-pin-inline" aria-label={`Pin ${item.pin}`}>
                          {item.pin}
                        </span>
                        <span className="seaproof-pin-line-text">
                          {item.text}
                          {item.note && <span className="seaproof-pin-line-note">{item.note}</span>}
                        </span>
                      </span>
                    </li>
                  ) : (
                    <li key={item.id} className="seaproof-message seaproof-from-you">
                      <span className="seaproof-bubble">{item.text}</span>
                    </li>
                  ),
                )}
                {busy && (
                  <li className="seaproof-message seaproof-from-assistant" aria-label="Sending">
                    <span className="seaproof-bubble seaproof-typing" aria-hidden="true">
                      <span />
                      <span />
                      <span />
                    </span>
                  </li>
                )}
                {pointing && <AssistantLine text={pointing} />}
              </ol>
              {pointing ? (
                <div className="seaproof-composer seaproof-composer-pointing">
                  <PinIcon />
                  <span className="seaproof-composer-hint">Pointing at the app</span>
                  <button type="button" className="seaproof-button seaproof-skip" aria-label="Skip" onClick={() => setPointing(null)}>
                    Skip
                    <kbd className="seaproof-kbd" aria-hidden="true">
                      Esc
                    </kbd>
                  </button>
                </div>
              ) : (
                <>
                  {!saved && suggestions.length > 0 && (
                    <div className="seaproof-chat-suggestions">
                      <SuggestionList suggestions={suggestions} voted={voted} onLink={(s) => void send(undefined, s.id)} onVote={(s) => void toggleVote(s)} />
                    </div>
                  )}
                  {(missingText || error) && (
                    <p id={`${id}-error`} className="seaproof-error seaproof-chat-error" role="alert">
                      {missingText && !error ? "Please write a few words, so the team knows what this is about." : error}
                    </p>
                  )}
                  {(shot || recording || (!saved && pins.length > 0)) && (
                    <div className="seaproof-pending">
                      {shot && (
                        <span className="seaproof-pending-item">
                          <button type="button" className="seaproof-pending-thumb" aria-label="Mark up the screenshot" onClick={() => void startMarking()}>
                            <img src={shot.url} alt="" />
                          </button>
                          <span className="seaproof-pending-text">
                            <span className="seaproof-attachment-title">{shotLabel(shot)}</span>
                            <span className="seaproof-attachment-meta">{saved ? "Sent with your next message" : "Tap to draw on it"}</span>
                          </span>
                          <button
                            type="button"
                            className="seaproof-icon-button"
                            aria-label="Remove the screenshot"
                            onClick={() => {
                              setShot(null);
                              setShotRemoved(true);
                            }}
                          >
                            <CloseIcon size={16} />
                          </button>
                        </span>
                      )}
                      {!saved && pins.length > 0 && (
                        <span className="seaproof-pending-item">
                          <PinIcon />
                          <span className="seaproof-pending-text">
                            <span className="seaproof-attachment-title">{pins.length === 1 ? "1 pin" : `${pins.length} pins`}</span>
                            <span className="seaproof-attachment-meta">Sent with your message</span>
                          </span>
                          <button type="button" className="seaproof-icon-button" aria-label="Remove the pins" onClick={removePins}>
                            <CloseIcon size={16} />
                          </button>
                        </span>
                      )}
                      {recording && (
                        <span className="seaproof-pending-item">
                          <VideoIcon />
                          <span className="seaproof-pending-text">
                            <span className="seaproof-attachment-title">Screen recording, {formatDuration(recording.durationMs)}</span>
                          </span>
                          <button type="button" className="seaproof-icon-button" aria-label="Remove the recording" onClick={() => setRecording(null)}>
                            <CloseIcon size={16} />
                          </button>
                        </span>
                      )}
                    </div>
                  )}
                  <div className="seaproof-composer">
                    <div className="seaproof-plus" ref={menuRef}>
                      <button
                        type="button"
                        className="seaproof-icon-button seaproof-plus-button"
                        aria-label="Add to the report"
                        aria-haspopup="menu"
                        aria-expanded={menuOpen}
                        disabled={busy}
                        onClick={() => setMenuOpen((o) => !o)}
                      >
                        <PlusIcon />
                      </button>
                      {menuOpen && (
                        <div className="seaproof-plus-menu" role="menu" aria-label="Add to the report">
                          <button type="button" role="menuitem" onClick={startPointing}>
                            <PinIcon />
                            Point at it
                          </button>
                          <button type="button" role="menuitem" onClick={goToAnotherScreen}>
                            <ScreensIcon />
                            Go to another screen
                          </button>
                          {offerScreenshot && (
                            <button type="button" role="menuitem" onClick={() => void startMarking()}>
                              <PenIcon />
                              Draw on the screenshot
                            </button>
                          )}
                          {offerRecording && (
                            <button type="button" role="menuitem" onClick={() => void startRecording()}>
                              <VideoIcon />
                              Record the screen
                            </button>
                          )}
                        </div>
                      )}
                    </div>
                    <label className="seaproof-visually-hidden" htmlFor={`${id}-message`}>
                      {saved ? "Add to your report" : prompt.label}
                    </label>
                    <textarea
                      id={`${id}-message`}
                      ref={textareaRef}
                      rows={1}
                      maxLength={10000}
                      value={draft}
                      aria-invalid={missingText}
                      aria-describedby={missingText || error ? `${id}-error` : undefined}
                      onChange={(e) => {
                        setDraft(e.target.value);
                        if (e.target.value.trim()) setMissingText(false);
                      }}
                      onKeyDown={(e) => {
                        // Enter sends, as in any chat; Shift+Enter starts a new line.
                        if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) {
                          e.preventDefault();
                          e.currentTarget.form?.requestSubmit();
                        }
                      }}
                      placeholder={saved ? "Add something…" : prompt.placeholder}
                    />
                    <button type="submit" className="seaproof-button seaproof-primary seaproof-round" aria-label={busy ? "Sending…" : "Send"} disabled={busy}>
                      <ArrowUpIcon />
                    </button>
                  </div>
                  {isTesterMode && !saved && <p className="seaproof-note seaproof-chat-note">Device details, console and network log are sent along.</p>}
                </>
              )}
              {showPoweredBy && <PoweredBy />}
            </form>
          )}
        </div>
      )}
    </div>
  );
}

/** The notes written at the pins, one per line: enough to send a report without other text. */
function pinNotes(pins: readonly Pin[]): string {
  return pins
    .map((p) => p.note?.trim())
    .filter(Boolean)
    .join("\n");
}

/** The pin moved by (dx, dy): its spot, its element's box and a moved note. */
function shiftPin<T extends Pin>(pin: T, dx: number, dy: number): T {
  if (dx === 0 && dy === 0) return pin;
  const { element, notePosition } = pin;
  return {
    ...pin,
    x: pin.x + dx,
    y: pin.y + dy,
    element: element && { ...element, box: { ...element.box, x: element.box.x + dx, y: element.box.y + dy } },
    notePosition: notePosition && { x: notePosition.x + dx, y: notePosition.y + dy },
  };
}

/** The page's scroll position while `active`. `onPanelScroll` runs when a panel of the app scrolls instead. */
function usePageScroll(active: boolean, onPanelScroll: () => void): Point {
  const [scroll, setScroll] = useState<Point>({ x: 0, y: 0 });
  const panel = useRef(onPanelScroll);
  panel.current = onPanelScroll;
  useEffect(() => {
    if (!active) return;
    let frame = 0;
    setScroll(pageScroll());
    const onScroll = (e: Event) => {
      if (isPageScroll(e.target)) {
        cancelAnimationFrame(frame);
        frame = requestAnimationFrame(() => setScroll(pageScroll()));
      } else if (e.target instanceof Element && !e.target.closest("[data-seaproof-ignore]")) {
        panel.current();
      }
    };
    document.addEventListener("scroll", onScroll, { capture: true, passive: true });
    return () => {
      cancelAnimationFrame(frame);
      document.removeEventListener("scroll", onScroll, { capture: true });
    };
  }, [active]);
  return scroll;
}

function clamp(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(value, max));
}

/** Testers see the longer pointing guide once per browser. Storage can be missing or blocked. */
function seenPointingGuide(): boolean {
  try {
    if (localStorage.getItem(POINTING_GUIDE_KEY)) return true;
    localStorage.setItem(POINTING_GUIDE_KEY, "1");
  } catch {
    // Without storage the guide is simply shown again next time.
  }
  return false;
}

function AssistantLine({ text, children }: { text: string; children?: ReactNode }) {
  return (
    <li className="seaproof-message seaproof-from-assistant">
      <span className="seaproof-assistant-row">
        <span className="seaproof-avatar" aria-hidden="true">
          <SparkleIcon size={14} />
        </span>
        <span className="seaproof-bubble">{text}</span>
      </span>
      {children}
    </li>
  );
}

/** Where "Powered by Seaproof" leads; the parameters tell the site which widget sent the visitor. */
export const poweredByUrl = "https://seaproof.io/?utm_source=widget&utm_medium=powered-by&utm_content=react";

/**
 * A small line at the bottom of the panel on plans that keep it. It opens in a new tab, and keeps the
 * referrer (no `noreferrer`), so the site can see which app the visitor came from.
 */
function PoweredBy() {
  return (
    <a className="seaproof-powered" href={poweredByUrl} target="_blank" rel="noopener">
      <SeaproofMark size={16} />
      <span>
        Powered by <span className="seaproof-wordmark">seaproof</span>
      </span>
      <span className="seaproof-visually-hidden"> (opens in a new tab)</span>
    </a>
  );
}

function formatDuration(ms: number): string {
  const seconds = Math.floor(ms / 1000);
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
}

/** Shown while the user goes to another screen of the app: back to the conversation, or point right away. */
function AwayBar({ onPoint, onBack }: { onPoint: () => void; onBack: () => void }) {
  return (
    <div className="seaproof-recording seaproof-away" role="status">
      Your report is waiting
      <span className="seaproof-recording-hint">Go to the screen, then point at it</span>
      <button type="button" onClick={onPoint}>
        <PinIcon size={16} />
        Point here
      </button>
      <button type="button" className="seaproof-away-back" onClick={onBack}>
        Back
      </button>
    </div>
  );
}

/** Shown while the dialog is hidden for recording, so the user can stop. */
function RecordingBar({ recorder, onStop }: { recorder: ScreenRecorder | null; onStop: () => void }) {
  const [elapsed, setElapsed] = useState(0);
  useEffect(() => {
    const timer = setInterval(() => setElapsed(recorder?.elapsedMs() ?? 0), 500);
    return () => clearInterval(timer);
  }, [recorder]);

  return (
    <div className="seaproof-recording" role="status">
      <span className="seaproof-recording-dot" aria-hidden="true" />
      Recording <span className="seaproof-recording-time">{formatDuration(elapsed)}</span>
      <span className="seaproof-recording-hint">Show the problem in the app</span>
      <button type="button" onClick={onStop}>
        <StopIcon />
        Stop
      </button>
    </div>
  );
}

/**
 * The admin's colour, as fallback variables: `--seaproof-primary` set by the app still wins.
 * The text colour on it is black or white, whichever reads better.
 */
function brandStyle(primary: string | null): CSSProperties | undefined {
  if (!primary || !/^#[0-9a-f]{6}$/i.test(primary)) return undefined;
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(primary.slice(i, i + 2), 16) / 255);
  const linear = (c: number) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  const luminance = 0.2126 * linear(r!) + 0.7152 * linear(g!) + 0.0722 * linear(b!);
  return {
    "--seaproof-brand-primary": primary,
    "--seaproof-brand-on-primary": luminance > 0.4 ? "#111111" : "#ffffff",
  } as CSSProperties;
}

/** An object URL for the project's logo, fetched once per version. */
function useLogoUrl(version: string | null, fetchLogo: () => Promise<Blob | undefined>): string | undefined {
  const [url, setUrl] = useState<string>();
  useEffect(() => {
    if (!version) return;
    let objectUrl: string | undefined;
    let cancelled = false;
    fetchLogo().then(
      (blob) => {
        if (cancelled || !blob) return;
        objectUrl = URL.createObjectURL(blob);
        setUrl(objectUrl);
      },
      // A missing logo must never get in the way of feedback.
      () => {},
    );
    return () => {
      cancelled = true;
      if (objectUrl) URL.revokeObjectURL(objectUrl);
      setUrl(undefined);
    };
  }, [version, fetchLogo]);
  return url;
}
