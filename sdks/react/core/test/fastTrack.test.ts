import { describe, expect, it } from "vitest";
import { canFastTrackType } from "../src/fastTrack";

describe("canFastTrackType", () => {
  const tester = { email: "po@shop.test", name: "Pia", group: "Decision makers", canFastTrack: true };

  it("offers Do it now only for the types the tester's group may use", () => {
    expect(canFastTrackType({ ...tester, fastTrackTypes: ["bug"] }, "bug")).toBe(true);
    expect(canFastTrackType({ ...tester, fastTrackTypes: ["bug"] }, "idea")).toBe(false);
  });

  it("covers every type but questions on servers without types, and nobody signed out", () => {
    expect(canFastTrackType(tester, "feedback")).toBe(true);
    expect(canFastTrackType(tester, "question")).toBe(false);
    expect(canFastTrackType({ ...tester, canFastTrack: false }, "bug")).toBe(false);
    expect(canFastTrackType(undefined, "bug")).toBe(false);
  });
});
