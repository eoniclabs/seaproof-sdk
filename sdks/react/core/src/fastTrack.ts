import type { FeedbackType, Tester } from "./types";

/** Whether a signed-in tester may ask Do it now for a report of this type; never for questions. */
export function canFastTrackType(tester: Tester | undefined, type: FeedbackType): boolean {
  if (!tester?.canFastTrack || type === "question") return false;
  return tester.fastTrackTypes ? tester.fastTrackTypes.includes(type) : true;
}
