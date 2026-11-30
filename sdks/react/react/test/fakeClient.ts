import { Diagnostics, type SeaproofClient } from "@seaproof/core";

/** A client that talks to no server: `submit` and `extras` say what it does. */
export function fakeClient(submit: SeaproofClient["submit"], isTesterMode = true, extras: Partial<SeaproofClient> = {}): SeaproofClient {
  return {
    submit,
    isTesterMode,
    environment: isTesterMode ? "test" : "production",
    environmentName: isTesterMode ? "QA" : "Prod",
    diagnostics: new Diagnostics(),
    sessionId: "session-1",
    captureException: () => {},
    whoAmI: async () => ({ projectId: "p1", projectName: "Shop", environment: isTesterMode ? "test" : "production" }),
    start: async () => {},
    log: () => {},
    subscribe: () => () => {},
    dispose: () => {},
    myFeedback: async () => [],
    myFeedbackItem: async () => {
      throw new Error("not found");
    },
    sendMessage: async () => {
      throw new Error("not found");
    },
    ideas: async () => [],
    vote: async () => {},
    unvote: async () => {},
    hasUnreadReply: () => false,
    branding: undefined,
    identify: () => {},
    logo: async () => undefined,
    assistSettings: async () => ({ suggestions: false, followUpQuestions: false }),
    suggest: async () => [],
    review: async () => ({ questions: [], limited: false }),
    addAttachments: async () => {},
    ...extras,
  };
}
