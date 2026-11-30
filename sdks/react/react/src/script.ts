import type { FeedbackType } from "@seaproof/core";

/** A shortcut offered under the assistant's last message. */
export type QuickReply = "point" | "pointAgain" | "record" | "done";

/** What the assistant says, and the shortcuts it offers. */
export interface AssistantTurn {
  text: string;
  quickReplies: QuickReply[];
}

export interface ScriptOptions {
  isTesterMode: boolean;
  /** Pointing at the app is offered (ADR 0039). */
  canPoint: boolean;
  canRecord: boolean;
}

/**
 * The conversation without AI: fixed lines that depend on the type and on what the user did.
 * The report is saved with the first message, so every later step only adds to it; Seaproof
 * Assist can replace these lines with its own without changing that.
 */
export const script = {
  greeting({ isTesterMode }: ScriptOptions): AssistantTurn {
    return {
      text: isTesterMode
        ? "What did you find? Describe it and send. A screenshot and the app's logs come along."
        : "Hi! What would you like to tell us?",
      quickReplies: [],
    };
  },

  saved(type: FeedbackType, number: number, options: ScriptOptions): AssistantTurn {
    const show = showOptions(type, options);
    switch (type) {
      case "bug":
        return {
          text: show.length
            ? `Thanks, it is saved as #${number}. Can you show us where it happens?`
            : `Thanks, it is saved as #${number}. Anything to add? Otherwise you are done.`,
          quickReplies: [...show, "done"],
        };
      case "idea":
        return { text: `Thanks for the idea, the team has it as #${number}. What would it help you do?`, quickReplies: ["done"] };
      case "question":
        return { text: `Thanks! The team answers here, and you find it under Your feedback (#${number}).`, quickReplies: ["done"] };
      default:
        return { text: `Thanks for telling us, it is saved as #${number}. Anything to add?`, quickReplies: [...show, "done"] };
    }
  },

  /** Seaproof Assist asks what the report is missing, after it is saved. */
  question(type: FeedbackType, number: number, question: string, first: boolean, options: ScriptOptions): AssistantTurn {
    return {
      text: first ? `Thanks, it is saved as #${number}. ${question}` : question,
      quickReplies: [...showOptions(type, options), "done"],
    };
  },

  added(number: number, what: "message" | "screenshot" | "recording"): AssistantTurn {
    const text =
      what === "screenshot"
        ? `The screenshot is attached to #${number}.`
        : what === "recording"
          ? `The recording is attached to #${number}.`
          : `Added to #${number}.`;
    return { text, quickReplies: ["done"] };
  },

  /** While pointing: what to do. Testers get the longer guide the first time. */
  pointing(firstTime: boolean): string {
    return firstTime
      ? "Move over the app: I outline what is under the pointer. Tap to place a pin, and write there what is wrong if you like. You can scroll, drag a note aside if it covers something, and reach other screens from the + menu."
      : "Tap where it happens. You can scroll.";
  },

  /** After a pin is placed. Before the report is saved, it goes along with the first message. */
  pinned(label: string, number: number | null, hasNote: boolean): AssistantTurn {
    if (number !== null) return { text: `Pinned to #${number}: ${label}. Anything to add about it?`, quickReplies: ["pointAgain", "done"] };
    return hasNote
      ? { text: `Got it: ${label}. Send it as it is, or tell us more first.`, quickReplies: [] }
      : { text: `Got it: ${label}. Now tell us what is wrong there.`, quickReplies: [] };
  },
};

/** "Show where" is offered for problems and opinions, never for ideas and questions. */
function showOptions(type: FeedbackType, { canPoint, canRecord }: ScriptOptions): QuickReply[] {
  if (type === "idea" || type === "question") return [];
  return [...(canPoint ? (["point"] as const) : []), ...(canRecord ? (["record"] as const) : [])];
}

export const quickReplyLabels: Record<QuickReply, string> = {
  point: "Show where",
  pointAgain: "Point at more",
  record: "Record the screen",
  done: "Done",
};
