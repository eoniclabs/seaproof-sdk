import { defineConfig } from "vitest/config";

// The widget tests drive whole conversations in jsdom and take 2-3 s each on a laptop; the CI VM
// runs them about twice as slowly, which crossed Vitest's 5 s default (pipeline 189). The timeout
// only catches a hang, so give it room.
export default defineConfig({ test: { environment: "jsdom", testTimeout: 20_000 } });
