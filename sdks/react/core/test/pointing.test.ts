import { afterEach, describe, expect, it, vi } from "vitest";
import { describeElement, elementAt, pinLabel, pinMessage, type PointedElement } from "../src";

function html(markup: string): HTMLElement {
  document.body.innerHTML = markup;
  return document.body;
}

function box(el: Element, width: number, height: number) {
  vi.spyOn(el, "getBoundingClientRect").mockReturnValue({ x: 10, y: 20, width, height, top: 20, left: 10, right: 10 + width, bottom: 20 + height, toJSON: () => ({}) });
}

afterEach(() => {
  vi.restoreAllMocks();
  document.body.innerHTML = "";
});

describe("describeElement", () => {
  it("names buttons, links and headings as a person would", () => {
    html(`<button id="b"> Pay <b>349 kr</b> </button><a id="a" href="/x">Terms</a><h2 id="h">Checkout</h2>`);
    expect(describeElement(document.getElementById("b")!)).toEqual({ role: "Button", name: "Pay 349 kr" });
    expect(describeElement(document.getElementById("a")!)).toEqual({ role: "Link", name: "Terms" });
    expect(describeElement(document.getElementById("h")!)).toEqual({ role: "Heading", name: "Checkout" });
  });

  it("prefers aria-label, alt and explicit roles", () => {
    html(`<div id="d" role="menuitem" aria-label="Settings">⚙</div><img id="i" alt="Logo" src="x.png">`);
    expect(describeElement(document.getElementById("d")!)).toEqual({ role: "Menu item", name: "Settings" });
    expect(describeElement(document.getElementById("i")!)).toEqual({ role: "Image", name: "Logo" });
  });

  it("names a field by its label, never by what was typed", () => {
    html(`<label for="e">Email</label><input id="e" value="jane@example.com"><input id="p" placeholder="Search" value="secret">`);
    expect(describeElement(document.getElementById("e")!)).toEqual({ role: "Field", name: "Email" });
    expect(describeElement(document.getElementById("p")!)).toEqual({ role: "Field", name: "Search" });
  });

  it("gives masked elements and password fields no name", () => {
    html(`<div data-seaproof-mask><button id="m">Card 4242</button></div><input id="pw" type="password" aria-label="Password">`);
    expect(describeElement(document.getElementById("m")!)).toEqual({ role: "Button", name: null });
    expect(describeElement(document.getElementById("pw")!)).toEqual({ role: "Field", name: null });
  });

  it("shortens long text", () => {
    html(`<p id="t">${"word ".repeat(40)}</p>`);
    expect(describeElement(document.getElementById("t")!).name).toHaveLength(60);
  });
});

describe("elementAt", () => {
  it("picks the closest interactive element and skips the widget", () => {
    html(`<button id="b"><span id="s">Pay</span></button><div data-seaproof-ignore><div id="veil"></div></div>`);
    const span = document.getElementById("s")!;
    box(document.getElementById("b")!, 120, 40);
    document.elementsFromPoint = () => [document.getElementById("veil")!, span, document.body];
    expect(elementAt(50, 30)).toEqual({ box: { x: 10, y: 20, width: 120, height: 40 }, role: "Button", name: "Pay" });
  });

  it("treats a large container as no element", () => {
    html(`<div id="page"></div>`);
    const page = document.getElementById("page")!;
    box(page, window.innerWidth, window.innerHeight);
    document.elementsFromPoint = () => [page, document.body];
    expect(elementAt(50, 30)).toBeNull();
  });
});

describe("pinMessage", () => {
  it("lists each pin with what it points at", () => {
    const button: PointedElement = { box: { x: 0, y: 0, width: 1, height: 1 }, role: "Button", name: "Pay" };
    expect(pinLabel(button)).toBe('Button "Pay"');
    expect(
      pinMessage([
        { number: 1, x: 0, y: 0, element: button },
        { number: 2, x: 5, y: 5, element: null, note: " Charges twice " },
      ]),
    ).toBe('Pin 1: Button "Pay"\nPin 2: a spot on the screen: "Charges twice"');
  });
});
