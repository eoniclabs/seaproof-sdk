import type { Pin, SeaproofClient } from "@seaproof/core";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { FeedbackWidget, SeaproofProvider } from "../src";
import { fakeClient } from "./fakeClient";

// Screenshots are taken and drawn by the browser; here each one is a named stand-in.
const core = vi.hoisted(() => ({ shots: 0, drawn: [] as Pin[][] }));
vi.mock("@seaproof/core", async (original) => ({
  ...(await original<typeof import("@seaproof/core")>()),
  captureScreenshotWithFrame: vi.fn(async () => ({
    file: new Blob([`shot ${++core.shots}`]),
    frame: { originX: 0, originY: 0, scale: 1 },
  })),
  drawPins: vi.fn(async (file: Blob, pins: Pin[]) => {
    core.drawn.push(pins);
    return new Blob([`${await file.text()} with pins ${pins.map((p) => p.number).join(",")}`]);
  }),
}));

beforeEach(() => {
  core.shots = 0;
  core.drawn = [];
  URL.createObjectURL = () => "blob:shot";
  URL.revokeObjectURL = () => {};
  const button = document.createElement("button");
  button.textContent = "Pay 349 kr";
  document.body.appendChild(button);
  vi.spyOn(button, "getBoundingClientRect").mockReturnValue(DOMRect.fromRect({ x: 40, y: 300, width: 120, height: 40 }));
  document.elementsFromPoint = () => [document.querySelector(".seaproof-pick")!, button, document.body];
});

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  document.body.innerHTML = "";
  scrollPageTo(0);
});

function setup() {
  const submit = vi.fn<SeaproofClient["submit"]>(async () => ({ id: "f1", number: 42 }));
  render(
    <SeaproofProvider apiKey="sp_test" client={fakeClient(submit)}>
      <FeedbackWidget />
    </SeaproofProvider>,
  );
  fireEvent.click(screen.getByRole("button", { name: "Feedback" }));
  return { submit };
}

async function pinAt(x: number, y: number) {
  fireEvent.click(screen.getByRole("button", { name: "Add to the report" }));
  fireEvent.click(screen.getByRole("menuitem", { name: "Point at it" }));
  const surface = document.querySelector(".seaproof-pick")!;
  fireEvent.pointerDown(surface, { clientX: x, clientY: y, pointerId: 1 });
  fireEvent.pointerUp(surface, { clientX: x, clientY: y, pointerId: 1 });
  fireEvent.click(screen.getByRole("button", { name: "Skip" }));
  await screen.findAllByText(/Got it: Button "Pay 349 kr"/);
  await waitFor(() => expect(screen.getByText("Screenshot, marked up")).toBeTruthy());
}

function scrollPageTo(y: number) {
  Object.defineProperty(window, "scrollY", { value: y, configurable: true });
  document.dispatchEvent(new Event("scroll"));
}

describe("pointing on more than one screen", () => {
  it("moves pins along with the page, and draws them where they were in the screenshot", async () => {
    setup();
    await waitFor(() => expect(core.shots).toBe(1));
    await pinAt(80, 320);
    expect(document.querySelector<HTMLElement>(".seaproof-outline")!.style.top).toBe("296px");

    await act(async () => {
      scrollPageTo(200);
      await new Promise((resolve) => requestAnimationFrame(resolve));
    });
    expect(document.querySelector<HTMLElement>(".seaproof-outline")!.style.top).toBe("96px");

    // The screenshot holds the whole page, so a pin after scrolling goes on it too, 200 pixels lower.
    await pinAt(90, 330);
    expect(core.shots).toBe(1);
    expect(core.drawn.at(-1)!.map((p) => [p.number, p.y])).toEqual([[1, 320], [2, 530]]);
  });

  it("takes a screenshot of each screen and sends them all with the first message", async () => {
    const { submit } = setup();
    await waitFor(() => expect(core.shots).toBe(1));
    await pinAt(80, 320);

    // A panel of the app scrolls: the screenshot no longer shows what the user sees.
    const panel = document.createElement("div");
    document.body.appendChild(panel);
    act(() => {
      panel.dispatchEvent(new Event("scroll"));
    });
    expect(document.querySelector(".seaproof-outline"), "pins of the earlier screen are no longer shown").toBeNull();

    await pinAt(90, 330);
    expect(core.shots).toBe(2);
    expect(core.drawn.at(-1)!.map((p) => p.number), "the new screenshot only has its own pins").toEqual([2]);

    const box = screen.getByLabelText("What happened?");
    fireEvent.change(box, { target: { value: "Paying fails on both screens" } });
    fireEvent.keyDown(box, { key: "Enter" });
    await waitFor(() => expect(submit).toHaveBeenCalled());
    const files = submit.mock.calls[0]![0].attachments!;
    expect(files.map((a) => a.fileName)).toEqual(["screenshot-marked-1.png", "screenshot-marked-2.png"]);
    expect(await Promise.all(files.map((a) => a.file.text()))).toEqual(["shot 1 with pins 1", "shot 2 with pins 2"]);
  });
});
