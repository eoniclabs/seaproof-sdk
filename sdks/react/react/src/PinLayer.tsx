import { elementAt, nearestPoint, pinLabel, type Pin, type PointedElement } from "@seaproof/core";
import { useEffect, useId, useLayoutEffect, useRef, useState, type CSSProperties, type PointerEvent as ReactPointerEvent, type RefObject } from "react";
import { CheckIcon, GripIcon } from "./icons";
import { TouchScroll } from "./scrollThrough";

/** Space between an element and its outline, in CSS pixels. Matches `drawPins` in the core. */
const PAD = 4;
/** Width of the note field next to a pin. */
const NOTE_WIDTH = 300;

type Point = { x: number; y: number };

/**
 * The pins over the paused app, and while `active` the surface that picks them: the element under
 * the pointer is outlined and named (`Button "Pay 349 kr"`), and a tap places a pin there. A touch
 * drag scrolls the app instead, as the wheel does. Right after, `noting` asks for an optional note
 * at the pin. Notes of pins that are not sent yet can be dragged aside, so they
 * cover nothing; a line keeps them tied to their pin.
 */
export function PinLayer({
  pins,
  active,
  noting,
  canMove,
  onPick,
  onNote,
  onMoveNote,
}: {
  pins: readonly Pin[];
  active: boolean;
  noting: Pin | null;
  /** Whether a pin's note can still be moved: only until it is sent. */
  canMove: (pin: Pin) => boolean;
  onPick: (pin: Omit<Pin, "number">) => void;
  onNote: (note: string | null, position: Point | null) => void;
  onMoveNote: (pin: Pin, position: Point) => void;
}) {
  const [hover, setHover] = useState<PointedElement | null>(null);
  const pressed = useRef(false);
  const frame = useRef(0);
  const pointer = useRef<Point | null>(null);
  const [touch] = useState(() => new TouchScroll());

  useEffect(() => {
    if (!active) {
      setHover(null);
      return;
    }
    // What is under a resting mouse changes when the app scrolls under it.
    const onScroll = () => pointer.current && track(pointer.current.x, pointer.current.y);
    document.addEventListener("scroll", onScroll, { capture: true, passive: true });
    return () => {
      document.removeEventListener("scroll", onScroll, { capture: true });
      cancelAnimationFrame(frame.current);
      touch.stopFlick();
    };
  }, [active, touch]);

  function track(x: number, y: number) {
    cancelAnimationFrame(frame.current);
    frame.current = requestAnimationFrame(() => setHover(elementAt(x, y)));
  }

  return (
    <div className="seaproof-pins">
      {pins.map((pin) => (
        <PinMark
          key={pin.number}
          pin={pin}
          showNote={pin.number !== noting?.number}
          movable={canMove(pin)}
          onMoved={(position) => onMoveNote(pin, position)}
        />
      ))}
      {active && (
        <div
          className="seaproof-pick"
          aria-hidden="true"
          onPointerMove={(e) => {
            if (touch.move(e.nativeEvent)) {
              cancelAnimationFrame(frame.current);
              setHover(null);
              return;
            }
            if (e.pointerType === "mouse") pointer.current = { x: e.clientX, y: e.clientY };
            if (e.pointerType === "mouse" || pressed.current) track(e.clientX, e.clientY);
          }}
          onPointerDown={(e) => {
            pressed.current = true;
            e.currentTarget.setPointerCapture?.(e.pointerId);
            touch.down(e.nativeEvent);
            track(e.clientX, e.clientY);
          }}
          onPointerLeave={() => {
            pointer.current = null;
            if (!pressed.current) setHover(null);
          }}
          onPointerCancel={() => {
            pressed.current = false;
            touch.cancel();
            setHover(null);
          }}
          onPointerUp={(e) => {
            if (!pressed.current) return;
            pressed.current = false;
            // A drag scrolled the app; only a tap places a pin.
            if (touch.up(e.nativeEvent)) return;
            cancelAnimationFrame(frame.current);
            onPick({ x: e.clientX, y: e.clientY, element: elementAt(e.clientX, e.clientY) });
          }}
        >
          {hover && (
            <>
              <span className="seaproof-outline seaproof-outline-hover" style={outlineStyle(hover)} />
              {pinLabel(hover) && (
                <span className="seaproof-pick-label" style={labelStyle(hover)}>
                  {pinLabel(hover)}
                </span>
              )}
            </>
          )}
        </div>
      )}
      {noting && <NoteField pin={noting} onDone={onNote} />}
    </div>
  );
}

function PinMark({ pin, showNote, movable, onMoved }: { pin: Pin; showNote: boolean; movable: boolean; onMoved: (position: Point) => void }) {
  const [x, y] = badgeAt(pin);
  const note = pin.note?.trim();
  const noteRef = useRef<HTMLSpanElement>(null);
  const drag = useDrag(pin.notePosition ?? null, onMoved);
  const position = drag.position;
  return (
    <span aria-hidden="true">
      {pin.element ? (
        <span className="seaproof-outline" style={outlineStyle(pin.element)} />
      ) : (
        <span className="seaproof-pin-ring" style={{ left: pin.x, top: pin.y }} />
      )}
      {showNote && note && position && <Leader from={[x, y]} to={noteRef} position={position} />}
      {/* The number sits on the outline's top-right corner, as on the marked screenshot. */}
      <span className="seaproof-pin" style={{ left: x, top: y }}>
        {pin.number}
      </span>
      {showNote && note && (
        <span
          ref={noteRef}
          className="seaproof-pin-note"
          data-movable={movable ? "" : undefined}
          title={movable ? "Drag to move" : undefined}
          style={position ? { left: position.x, top: position.y, maxWidth: 240 } : beside(x, y, 240, bottomOf(pin))}
          onPointerDown={movable ? (e) => drag.start(e, noteRef.current) : undefined}
        >
          {note}
        </span>
      )}
    </span>
  );
}

/** A small field at the pin: what is wrong here. Enter keeps it, Esc or Skip goes on without. The grip moves it. */
function NoteField({ pin, onDone }: { pin: Pin; onDone: (note: string | null, position: Point | null) => void }) {
  const [value, setValue] = useState("");
  const id = useId();
  const formRef = useRef<HTMLFormElement>(null);
  const [x, y] = badgeAt(pin);
  const drag = useDrag(null, () => {});
  const position = drag.position;
  return (
    <>
      {position && <Leader from={[x, y]} to={formRef} position={position} />}
      <form
        ref={formRef}
        className="seaproof-note-field"
        style={position ? { left: position.x, top: position.y, maxWidth: NOTE_WIDTH } : beside(x, y, NOTE_WIDTH, bottomOf(pin))}
        onSubmit={(e) => {
          e.preventDefault();
          onDone(value.trim() || null, position);
        }}
      >
        <button type="button" className="seaproof-note-grip" aria-label="Move the note" onPointerDown={(e) => drag.start(e, formRef.current)}>
          <GripIcon />
        </button>
        <label className="seaproof-visually-hidden" htmlFor={id}>
          Note for pin {pin.number}
        </label>
        <input
          id={id}
          // The field appears because the user just tapped: it is what they act on next.
          autoFocus
          maxLength={500}
          value={value}
          placeholder="What is wrong here? (optional)"
          onChange={(e) => setValue(e.target.value)}
        />
        <button type="submit" className="seaproof-icon-button" aria-label="Save the note">
          <CheckIcon />
        </button>
        <button type="button" className="seaproof-button seaproof-note-skip" onClick={() => onDone(null, null)}>
          Skip
        </button>
      </form>
    </>
  );
}

/** Dragging something by its top-left corner. `onMoved` gets where it was let go. */
function useDrag(initial: Point | null, onMoved: (position: Point) => void) {
  const [position, setPosition] = useState<Point | null>(initial);
  useEffect(() => setPosition(initial), [initial]);
  function start(e: ReactPointerEvent<HTMLElement>, element: HTMLElement | null) {
    if (!element) return;
    e.preventDefault();
    const rect = element.getBoundingClientRect();
    const grab = { x: e.clientX - rect.left, y: e.clientY - rect.top };
    const target = e.currentTarget;
    target.setPointerCapture?.(e.pointerId);
    let last: Point = { x: rect.left, y: rect.top };
    const move = (ev: PointerEvent) => {
      // Kept inside the window, so a note can never be dragged out of reach.
      last = {
        x: clamp(ev.clientX - grab.x, 0, window.innerWidth - rect.width),
        y: clamp(ev.clientY - grab.y, 0, window.innerHeight - rect.height),
      };
      setPosition(last);
    };
    const up = () => {
      target.removeEventListener("pointermove", move);
      target.removeEventListener("pointerup", up);
      target.removeEventListener("pointercancel", up);
      onMoved(last);
    };
    target.addEventListener("pointermove", move);
    target.addEventListener("pointerup", up);
    target.addEventListener("pointercancel", up);
  }
  return { position, start };
}

/** The line from a pin's number to its moved note. */
function Leader({ from, to, position }: { from: [number, number]; to: RefObject<HTMLElement | null>; position: Point }) {
  const [end, setEnd] = useState<[number, number] | null>(null);
  useLayoutEffect(() => {
    const rect = to.current?.getBoundingClientRect();
    if (rect) setEnd(nearestPoint(from[0], from[1], rect.left, rect.top, rect.width, rect.height));
  }, [from[0], from[1], position.x, position.y, to]);
  if (!end) return null;
  return (
    <svg className="seaproof-leader" width="100%" height="100%">
      <line x1={from[0]} y1={from[1]} x2={end[0]} y2={end[1]} />
    </svg>
  );
}

function clamp(value: number, min: number, max: number) {
  return Math.max(min, Math.min(value, Math.max(min, max)));
}

/** Where the pin's number sits: on the outline's top-right corner, or on the spot itself. */
function badgeAt(pin: Pin): [number, number] {
  const box = pin.element?.box;
  return box ? [box.x + box.width + PAD, box.y - PAD] : [pin.x, pin.y];
}

/**
 * To the right of the number, or to its left when it would run off the window. On a narrow screen,
 * where neither fits, below the pin, so the note does not cover what it is about.
 */
function beside(x: number, y: number, preferred: number, below: number): CSSProperties {
  const viewport = typeof window === "undefined" ? Infinity : window.innerWidth;
  const width = Math.min(preferred, viewport - 16);
  if (x + 18 + width <= viewport - 8) return { left: x + 18, top: Math.max(8, y - 18), maxWidth: width };
  if (x - 18 - width >= 8) return { left: x - 18 - width, top: Math.max(8, y - 18), maxWidth: width };
  return { left: 8, top: below + 10, maxWidth: width };
}

/** The bottom edge of what a pin marks. */
function bottomOf(pin: Pin): number {
  const box = pin.element?.box;
  return box ? box.y + box.height + PAD : pin.y + 20;
}

function outlineStyle({ box }: PointedElement): CSSProperties {
  return { left: box.x - PAD, top: box.y - PAD, width: box.width + PAD * 2, height: box.height + PAD * 2 };
}

/** Above the element, or below it when there is no room at the top of the window. */
function labelStyle({ box }: PointedElement): CSSProperties {
  return box.y > 36 ? { left: box.x - PAD, top: box.y - PAD - 30 } : { left: box.x - PAD, top: box.y + box.height + PAD + 6 };
}
