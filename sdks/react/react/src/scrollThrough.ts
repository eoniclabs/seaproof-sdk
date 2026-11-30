/**
 * Scrolling the app through the veil (ADR 0039). The veil keeps taps from reaching the app, but
 * scrolling is part of showing where something is, so wheel and touch drags are passed on to what
 * is under them: a scrolling panel of the app, or else the page.
 */

type Point = { x: number; y: number };

/** How far a finger moves before a touch counts as scrolling, not a tap. */
const SLOP = 10;
/** Below this speed (pixels per millisecond) a flick stops. */
const MIN_SPEED = 0.02;
/** How much of its speed a flick keeps per frame. */
const FRICTION = 0.95;
/** Lines and pages of a wheel event in pixels, for mice that report them. */
const LINE = 16;

/** The page's scroll position. */
export function pageScroll(): Point {
  return { x: window.scrollX, y: window.scrollY };
}

/** Whether a scroll event comes from the page itself rather than a panel inside it. */
export function isPageScroll(target: EventTarget | null): boolean {
  return target === document || target === document.documentElement || target === document.body || target === document.scrollingElement;
}

/**
 * What a scroll by (dx, dy) at the point should move: the closest panel of the app under it that
 * can still scroll that way, or the page. Seaproof's own elements are looked through.
 */
export function scrollTargetAt(x: number, y: number, dx: number, dy: number): Element | null {
  const page = document.scrollingElement;
  for (const element of document.elementsFromPoint(x, y)) {
    if (element.closest("[data-seaproof-ignore]")) continue;
    for (let node: Element | null = element; node && node !== page && node !== document.body; node = node.parentElement) {
      if (canScroll(node, dx, dy)) return node;
    }
    break;
  }
  return page;
}

function canScroll(element: Element, dx: number, dy: number): boolean {
  const style = getComputedStyle(element);
  const scrolls = (overflow: string) => overflow === "auto" || overflow === "scroll" || overflow === "overlay";
  const vertical =
    dy !== 0 && scrolls(style.overflowY) && (dy > 0 ? element.scrollTop + element.clientHeight < element.scrollHeight - 1 : element.scrollTop > 0);
  const horizontal =
    dx !== 0 && scrolls(style.overflowX) && (dx > 0 ? element.scrollLeft + element.clientWidth < element.scrollWidth - 1 : element.scrollLeft > 0);
  return vertical || horizontal;
}

/** A wheel or trackpad scroll over the veil scrolls what is under it. */
export function scrollByWheel(e: WheelEvent): void {
  const unit = e.deltaMode === 1 ? LINE : e.deltaMode === 2 ? window.innerHeight : 1;
  const dx = e.deltaX * unit;
  const dy = e.deltaY * unit;
  const target = scrollTargetAt(e.clientX, e.clientY, dx, dy);
  if (!target) return;
  e.preventDefault();
  target.scrollBy({ left: dx, top: dy });
}

/**
 * Touch drags on the veil scroll the app, with a flick at the end. A touch that stays within a few
 * pixels is a tap, which the caller handles (placing a pin, while pointing).
 */
export class TouchScroll {
  private start: (Point & { id: number }) | null = null;
  private last: (Point & { time: number }) | null = null;
  private target: Element | null = null;
  private velocity: Point = { x: 0, y: 0 };
  private frame = 0;

  /** Whether a drag is scrolling now. */
  scrolling = false;

  down(e: PointerEvent): void {
    this.stopFlick();
    if (e.pointerType === "mouse") return;
    this.start = { x: e.clientX, y: e.clientY, id: e.pointerId };
    this.last = { x: e.clientX, y: e.clientY, time: e.timeStamp };
    this.scrolling = false;
    this.target = null;
  }

  /** True while the drag scrolls, so the caller leaves it alone. */
  move(e: PointerEvent): boolean {
    const { start, last } = this;
    if (!start || !last || e.pointerId !== start.id) return false;
    if (!this.scrolling) {
      if (Math.hypot(e.clientX - start.x, e.clientY - start.y) < SLOP) return false;
      this.scrolling = true;
      this.target = scrollTargetAt(start.x, start.y, start.x - e.clientX, start.y - e.clientY);
    }
    const dx = last.x - e.clientX;
    const dy = last.y - e.clientY;
    const dt = Math.max(1, e.timeStamp - last.time);
    this.velocity = { x: dx / dt, y: dy / dt };
    this.last = { x: e.clientX, y: e.clientY, time: e.timeStamp };
    this.target?.scrollBy({ left: dx, top: dy });
    return true;
  }

  /** True when the touch was a scroll, not a tap. */
  up(e: PointerEvent): boolean {
    if (!this.start || e.pointerId !== this.start.id) return false;
    const scrolled = this.scrolling;
    this.start = null;
    this.scrolling = false;
    if (scrolled) this.flick();
    return scrolled;
  }

  cancel(): void {
    this.start = null;
    this.scrolling = false;
  }

  /** Stops a flick that is still running. */
  stopFlick(): void {
    cancelAnimationFrame(this.frame);
  }

  private flick() {
    const target = this.target;
    let { x, y } = this.velocity;
    let time = performance.now();
    const step = (now: number) => {
      const dt = Math.min(32, now - time);
      time = now;
      target?.scrollBy({ left: x * dt, top: y * dt });
      x *= FRICTION;
      y *= FRICTION;
      if (Math.hypot(x, y) > MIN_SPEED) this.frame = requestAnimationFrame(step);
    };
    if (Math.hypot(x, y) > MIN_SPEED) this.frame = requestAnimationFrame(step);
  }
}
