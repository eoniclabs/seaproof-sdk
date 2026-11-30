/** A box in viewport pixels (CSS pixels, relative to the top-left of the window). */
export interface Box {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** What the user pointed at: the element's box and how to name it, or only the spot. */
export interface PointedElement {
  box: Box;
  /** "Button", "Link", "Field"… or null when the element has no clear role. */
  role: string | null;
  /** Its accessible name, or null when it has none or is masked. Typed values are never read. */
  name: string | null;
}

/** One pin, numbered from 1 in the order it was placed. */
export interface Pin {
  number: number;
  /** Where the user tapped, in viewport pixels. */
  x: number;
  y: number;
  element: PointedElement | null;
  /** What the user wrote at the pin, if anything. Drawn next to it in the screenshot. */
  note?: string | null;
  /**
   * Where the user moved the note so it covers nothing: its top-left corner, in viewport pixels.
   * Without it the note sits beside the pin's number.
   */
  notePosition?: { x: number; y: number } | null;
}

/** How the screenshot maps to the viewport: image pixel = (viewport pixel − origin) × scale. */
export interface ScreenshotFrame {
  originX: number;
  originY: number;
  scale: number;
}

const INTERACTIVE = [
  "a[href]",
  "button",
  "input:not([type=hidden])",
  "select",
  "textarea",
  "summary",
  "label",
  "[role=button]",
  "[role=link]",
  "[role=tab]",
  "[role=menuitem]",
  "[role=checkbox]",
  "[role=radio]",
  "[role=switch]",
  "[role=option]",
  "[contenteditable=true]",
].join(",");

const SIMPLE = "img,svg,h1,h2,h3,h4,h5,h6,li,tr,td,th,p";

/** Above this share of the window an element is a layout container, not what the user means. */
const MAX_SHARE = 0.4;
const MAX_NAME = 60;

/**
 * The element under a point, skipping the widget itself (`data-seaproof-ignore`). Prefers the
 * closest interactive element (a button rather than the icon inside it); a large container counts
 * as "no element", so the pin marks the spot instead of outlining half the page.
 */
export function elementAt(x: number, y: number, doc: Document = document): PointedElement | null {
  const view = doc.defaultView;
  const area = (view?.innerWidth ?? 0) * (view?.innerHeight ?? 0);
  const hit = doc.elementsFromPoint(x, y).find((el) => !el.closest("[data-seaproof-ignore]"));
  if (!hit || hit === doc.documentElement || hit === doc.body) return null;
  const target = hit.closest(INTERACTIVE) ?? hit.closest(SIMPLE) ?? hit;
  const rect = target.getBoundingClientRect();
  if (rect.width === 0 || rect.height === 0) return null;
  if (area > 0 && (rect.width * rect.height) / area > MAX_SHARE) return null;
  return { box: { x: rect.x, y: rect.y, width: rect.width, height: rect.height }, ...describeElement(target) };
}

/** The role and accessible name of an element, as a person would say it. */
export function describeElement(el: Element): { role: string | null; name: string | null } {
  return { role: roleOf(el), name: isMasked(el) ? null : nameOf(el) };
}

/** `Button "Pay 349 kr"`, `Image`, `"Shipping"` or null. */
export function pinLabel(element: PointedElement | null): string | null {
  if (!element) return null;
  const { role, name } = element;
  if (role && name) return `${role} "${name}"`;
  return role ?? (name ? `"${name}"` : null);
}

/** The text that tells the team what the pins point at, one line per pin, with what was written there. */
export function pinMessage(pins: readonly Pin[]): string {
  return pins
    .map((p) => {
      const note = p.note?.trim();
      return `Pin ${p.number}: ${pinLabel(p.element) ?? "a spot on the screen"}${note ? `: "${note}"` : ""}`;
    })
    .join("\n");
}

function isMasked(el: Element): boolean {
  if (el.closest("[data-seaproof-mask]")) return true;
  return el instanceof HTMLInputElement && el.type === "password";
}

function roleOf(el: Element): string | null {
  const explicit = el.getAttribute("role");
  if (explicit) return capitalize(explicit.replace(/item$/, " item"));
  const tag = el.tagName.toLowerCase();
  switch (tag) {
    case "button":
    case "summary":
      return "Button";
    case "a":
      return "Link";
    case "select":
      return "List";
    case "textarea":
      return "Field";
    case "img":
    case "svg":
      return "Image";
    case "li":
      return "List item";
    case "tr":
      return "Row";
    case "td":
    case "th":
      return "Cell";
    case "label":
      return "Label";
    case "p":
      return "Text";
    case "input": {
      const type = (el as HTMLInputElement).type;
      if (type === "checkbox") return "Checkbox";
      if (type === "radio") return "Option";
      if (type === "button" || type === "submit" || type === "reset") return "Button";
      return "Field";
    }
  }
  return /^h[1-6]$/.test(tag) ? "Heading" : null;
}

function nameOf(el: Element): string | null {
  const aria = el.getAttribute("aria-label");
  if (aria?.trim()) return clip(aria);
  const labelledBy = el.getAttribute("aria-labelledby");
  if (labelledBy) {
    const text = labelledBy
      .split(/\s+/)
      .map((id) => el.ownerDocument.getElementById(id)?.textContent ?? "")
      .join(" ");
    if (text.trim()) return clip(text);
  }
  if (el instanceof HTMLImageElement) return el.alt.trim() ? clip(el.alt) : null;
  if (el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement || el instanceof HTMLSelectElement) {
    // Never the value: only what the field is called.
    if (el instanceof HTMLInputElement && ["button", "submit", "reset"].includes(el.type) && el.value.trim()) return clip(el.value);
    const label = el.labels?.[0]?.textContent;
    if (label?.trim()) return clip(label);
    const placeholder = el.getAttribute("placeholder");
    return placeholder?.trim() ? clip(placeholder) : null;
  }
  const title = el.getAttribute("title");
  if (title?.trim()) return clip(title);
  const text = el.textContent ?? "";
  return text.trim() ? clip(text) : null;
}

function clip(text: string): string {
  const flat = text.replace(/\s+/g, " ").trim();
  return flat.length > MAX_NAME ? `${flat.slice(0, MAX_NAME - 1)}…` : flat;
}

function capitalize(text: string): string {
  return text.charAt(0).toUpperCase() + text.slice(1);
}

const SIGNAL = "#e8590c";

/**
 * Draws numbered pins, and an outline around each element, into a screenshot. The result has the
 * screenshot's full size, like a marked-up screenshot from the annotator.
 */
export async function drawPins(screenshot: Blob, pins: readonly Pin[], frame: ScreenshotFrame): Promise<Blob> {
  const image = await loadImage(screenshot);
  const canvas = document.createElement("canvas");
  canvas.width = image.naturalWidth;
  canvas.height = image.naturalHeight;
  const ctx = canvas.getContext("2d");
  if (!ctx) return screenshot;
  ctx.drawImage(image, 0, 0);
  const px = (x: number) => (x - frame.originX) * frame.scale;
  const py = (y: number) => (y - frame.originY) * frame.scale;
  const line = Math.max(3, Math.round(3 * frame.scale));
  const radius = 12 * frame.scale;
  for (const pin of pins) {
    ctx.lineWidth = line;
    ctx.strokeStyle = SIGNAL;
    let cx = px(pin.x);
    let cy = py(pin.y);
    const box = pin.element?.box;
    if (box) {
      const pad = 4 * frame.scale;
      ctx.beginPath();
      ctx.roundRect(px(box.x) - pad, py(box.y) - pad, box.width * frame.scale + pad * 2, box.height * frame.scale + pad * 2, 8 * frame.scale);
      ctx.stroke();
      // The number sits on the outline's top-right corner, like in the widget.
      cx = px(box.x + box.width) + pad;
      cy = py(box.y) - pad;
    } else {
      ctx.beginPath();
      ctx.arc(cx, cy, radius * 1.6, 0, Math.PI * 2);
      ctx.stroke();
    }
    ctx.beginPath();
    ctx.arc(cx, cy, radius, 0, Math.PI * 2);
    ctx.fillStyle = SIGNAL;
    ctx.fill();
    ctx.fillStyle = "#fff";
    ctx.font = `700 ${Math.round(13 * frame.scale)}px Inter, system-ui, sans-serif`;
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText(String(pin.number), cx, cy + frame.scale);
    const note = pin.note?.trim();
    if (note) {
      const moved = pin.notePosition ? { x: px(pin.notePosition.x), y: py(pin.notePosition.y) } : null;
      drawNote(ctx, note, cx, cy, radius, frame.scale, canvas.width, moved);
    }
  }
  return new Promise((resolve) => canvas.toBlob((blob) => resolve(blob ?? screenshot), "image/png"));
}

const NOTE_INK = "#0a1f2e";
const NOTE_MAX_WIDTH = 240;
const NOTE_MAX_LINES = 4;

/** The user's note as a dark label beside the pin's number: to the right, or to the left when there is no room. */
function drawNote(
  ctx: CanvasRenderingContext2D,
  note: string,
  cx: number,
  cy: number,
  radius: number,
  scale: number,
  canvasWidth: number,
  moved: { x: number; y: number } | null,
) {
  const size = Math.round(13 * scale);
  const pad = 8 * scale;
  const lineHeight = Math.round(size * 1.35);
  ctx.font = `600 ${size}px Inter, system-ui, sans-serif`;
  const lines = wrap(ctx, note, NOTE_MAX_WIDTH * scale);
  const width = Math.max(...lines.map((l) => ctx.measureText(l).width)) + pad * 2;
  const height = lines.length * lineHeight + pad * 2;
  const gap = 6 * scale;
  const right = cx + radius + gap;
  const x = moved?.x ?? (right + width <= canvasWidth ? right : Math.max(0, cx - radius - gap - width));
  const y = moved?.y ?? Math.max(0, cy - height / 2);
  if (moved) {
    // A moved note keeps a line to its pin, so it is clear what it belongs to.
    const [lx, ly] = nearestPoint(cx, cy, x, y, width, height);
    // From the edge of the number's circle, so the line never crosses the number.
    const length = Math.hypot(lx - cx, ly - cy) || 1;
    ctx.beginPath();
    ctx.moveTo(cx + ((lx - cx) / length) * radius, cy + ((ly - cy) / length) * radius);
    ctx.lineTo(lx, ly);
    ctx.lineWidth = Math.max(2, 2 * scale);
    ctx.strokeStyle = NOTE_INK;
    ctx.stroke();
  }
  ctx.beginPath();
  ctx.roundRect(x, y, width, height, 8 * scale);
  ctx.fillStyle = NOTE_INK;
  ctx.fill();
  ctx.fillStyle = "#fff";
  ctx.textAlign = "left";
  ctx.textBaseline = "top";
  lines.forEach((line, i) => ctx.fillText(line, x + pad, y + pad + i * lineHeight));
}

/** The point of a rectangle closest to (px, py): where a line from a pin meets its note. */
export function nearestPoint(px: number, py: number, x: number, y: number, width: number, height: number): [number, number] {
  return [Math.min(Math.max(px, x), x + width), Math.min(Math.max(py, y), y + height)];
}

/** Breaks text into lines that fit, at most {@link NOTE_MAX_LINES}; the last one ends in "…" when cut. */
function wrap(ctx: CanvasRenderingContext2D, text: string, maxWidth: number): string[] {
  const lines: string[] = [];
  let line = "";
  for (const word of text.replace(/\s+/g, " ").split(" ")) {
    const next = line ? `${line} ${word}` : word;
    if (ctx.measureText(next).width <= maxWidth || !line) line = next;
    else {
      lines.push(line);
      line = word;
    }
  }
  if (line) lines.push(line);
  if (lines.length <= NOTE_MAX_LINES) return lines;
  const kept = lines.slice(0, NOTE_MAX_LINES);
  kept[NOTE_MAX_LINES - 1] = `${kept[NOTE_MAX_LINES - 1]}…`;
  return kept;
}

function loadImage(blob: Blob): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(blob);
    const img = new Image();
    img.onload = () => {
      URL.revokeObjectURL(url);
      resolve(img);
    };
    img.onerror = () => {
      URL.revokeObjectURL(url);
      reject(new Error("Seaproof: the screenshot could not be read."));
    };
    img.src = url;
  });
}
