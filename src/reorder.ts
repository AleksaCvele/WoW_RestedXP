// Drag-to-reorder for the character list (custom order).
//
// Uses pointer events instead of HTML5 drag-and-drop: on Windows, Tauri's file-drop
// handling swallows HTML5 drag events inside the webview.
//
// * Mouse: press anywhere on a card that isn't a control, move 5 px, drag.
// * Touch / pen: drag the grip on the left edge (elsewhere the list scrolls as usual).
// * Keyboard: focus a card and press Alt + ↑ / ↓.

const ITEM = "[data-sortable]";
const DRAG_THRESHOLD = 5;
/** Distance from the list's top/bottom edge at which it starts scrolling while dragging. */
const EDGE = 36;
const MAX_SCROLL_STEP = 14;
const INTERACTIVE = "button, select, input, textarea, a, label, [data-action]";

export interface ReorderHandlers {
  /** A drag started: stop re-rendering the list until onEnd. */
  onStart(): void;
  /** Called when a drag or key press ends: the items' keys in their new on-screen order,
   *  or null if nothing moved. */
  onEnd(keys: string[] | null): void;
}

interface Drag {
  item: HTMLElement;
  pointerId: number;
  startY: number;
  /** Pointer position minus the item's top edge when the drag started. */
  grabOffset: number;
  lastY: number;
  active: boolean;
  startKeys: string;
  scrollFrame: number;
}

function keysOf(list: HTMLElement): string[] {
  return [...list.querySelectorAll<HTMLElement>(ITEM)].map((el) => el.dataset.key ?? "");
}

export function enableReorder(list: HTMLElement, handlers: ReorderHandlers): void {
  let drag: Drag | null = null;

  /** Moves the dragged item to the slot under the pointer and keeps it under the pointer. */
  const follow = (y: number) => {
    if (!drag) return;
    const { item } = drag;
    const siblings = [...list.querySelectorAll<HTMLElement>(ITEM)].filter((el) => el !== item);
    const before = siblings.find((el) => {
      const r = el.getBoundingClientRect();
      return y < r.top + r.height / 2;
    });
    const parent = item.parentElement!;
    if (before) {
      if (item.nextElementSibling !== before) parent.insertBefore(item, before);
    } else if (siblings.length && item !== parent.lastElementChild) {
      siblings[siblings.length - 1].after(item);
    }
    item.style.transform = "";
    const naturalTop = item.getBoundingClientRect().top;
    item.style.transform = `translateY(${y - drag.grabOffset - naturalTop}px)`;
  };

  const autoScroll = () => {
    if (!drag?.active) return;
    const r = list.getBoundingClientRect();
    let step = 0;
    if (drag.lastY < r.top + EDGE) step = -Math.ceil(((r.top + EDGE - drag.lastY) / EDGE) * MAX_SCROLL_STEP);
    else if (drag.lastY > r.bottom - EDGE) step = Math.ceil(((drag.lastY - (r.bottom - EDGE)) / EDGE) * MAX_SCROLL_STEP);
    if (step) {
      const before = list.scrollTop;
      list.scrollTop += step;
      if (list.scrollTop !== before) follow(drag.lastY);
    }
    drag.scrollFrame = requestAnimationFrame(autoScroll);
  };

  const start = () => {
    if (!drag) return;
    drag.active = true;
    // Capture on the list, never on the dragged item: the item is moved around the DOM
    // while dragging, and moving the capturing element releases the capture, which
    // ended the drag after the first swap (it could only move one place at a time).
    try {
      list.setPointerCapture(drag.pointerId);
    } catch {
      // No active pointer with that id (synthetic events): moves still reach the list.
    }
    drag.item.classList.add("dragging");
    list.classList.add("reordering");
    handlers.onStart();
    drag.scrollFrame = requestAnimationFrame(autoScroll);
  };

  const stopClick = (e: Event) => e.stopPropagation();

  const finish = () => {
    if (!drag) return;
    const { item, active, startKeys, scrollFrame } = drag;
    drag = null;
    cancelAnimationFrame(scrollFrame);
    if (!active) return;
    item.style.transform = "";
    item.classList.remove("dragging");
    list.classList.remove("reordering");
    // The click that follows a drag (same input event) must not open menus or toggle anything.
    window.addEventListener("click", stopClick, true);
    window.setTimeout(() => window.removeEventListener("click", stopClick, true), 0);
    const keys = keysOf(list);
    handlers.onEnd(keys.join("\n") !== startKeys ? keys : null);
  };

  list.addEventListener("pointerdown", (e) => {
    if (e.button !== 0 || drag) return;
    const target = e.target as HTMLElement;
    const item = target.closest<HTMLElement>(ITEM);
    if (!item || !list.contains(item)) return;
    const onGrip = !!target.closest("[data-grip]");
    if (!onGrip && (e.pointerType !== "mouse" || target.closest(INTERACTIVE))) return;
    if (onGrip) e.preventDefault(); // no text selection / touch scrolling from the grip
    drag = {
      item,
      pointerId: e.pointerId,
      startY: e.clientY,
      grabOffset: e.clientY - item.getBoundingClientRect().top,
      lastY: e.clientY,
      active: false,
      startKeys: keysOf(list).join("\n"),
      scrollFrame: 0,
    };
  });

  list.addEventListener("pointermove", (e) => {
    if (!drag || e.pointerId !== drag.pointerId) return;
    drag.lastY = e.clientY;
    if (!drag.active) {
      if (Math.abs(e.clientY - drag.startY) < DRAG_THRESHOLD) return;
      start();
    }
    e.preventDefault();
    follow(e.clientY);
  });

  const end = (e: PointerEvent) => {
    if (drag && e.pointerId === drag.pointerId) finish();
  };
  list.addEventListener("pointerup", end);
  list.addEventListener("pointercancel", end);
  list.addEventListener("lostpointercapture", end);

  list.addEventListener("keydown", (e) => {
    if (!e.altKey || (e.key !== "ArrowUp" && e.key !== "ArrowDown")) return;
    const item = (e.target as HTMLElement).closest<HTMLElement>(ITEM);
    if (!item || e.target !== item) return;
    e.preventDefault();
    const before = keysOf(list).join("\n");
    if (e.key === "ArrowUp" && item.previousElementSibling?.matches(ITEM)) {
      item.previousElementSibling.before(item);
    } else if (e.key === "ArrowDown" && item.nextElementSibling?.matches(ITEM)) {
      item.nextElementSibling.after(item);
    }
    const keys = keysOf(list);
    if (keys.join("\n") !== before) {
      handlers.onEnd(keys);
      // The list is re-rendered: put the focus back on the moved character.
      const key = item.dataset.key ?? "";
      list.querySelector<HTMLElement>(`${ITEM}[data-key="${CSS.escape(key)}"]`)?.focus();
    }
  });
}
