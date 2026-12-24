// Paint only. The real selection, IME, scrolling and undo all belong to WebKit.
"use strict";

window.installWriterCaret = function ({ ir, composing, caretRect, source }) {
  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
  const caret = document.createElement("div");
  caret.className = "writer-caret";
  caret.setAttribute("aria-hidden", "true");
  caret.hidden = true;
  document.body.appendChild(caret);
  const resize = new ResizeObserver(reposition);

  let frame = 0, last = null, snap = true;
  const blink = caret.animate([
    { opacity: 1, easing: "ease-in-out" }, { opacity: 0, easing: "ease-in-out" }, { opacity: 1 }
  ], { duration: 1200, iterations: Infinity });
  blink.pause();

  function nativeCaret() {
    if (last) {
      last.root.classList.remove("writer-has-caret");
      resize.disconnect();
      caret.hidden = true;
      blink.pause();
      last = null;
    }
    snap = true;
  }

  function draw() {
    frame = 0;
    const root = ir()?.element, selection = window.getSelection();
    if (!root || document.activeElement !== root || document.hidden || !document.hasFocus() ||
        reduced.matches || composing() || !selection.isCollapsed || !selection.rangeCount ||
        !root.contains(selection.focusNode)) return nativeCaret();

    const node = selection.focusNode;
    if (node.nodeType !== Node.TEXT_NODE || node.parentElement.closest(
      '.vditor-ir__marker--info, [contenteditable="false"], table, [dir="rtl"]')) return nativeCaret();

    // Leave ambiguous line wraps, hidden markers and clipped carets to the system.
    const range = selection.getRangeAt(0);
    if (range.getClientRects().length > 1) return nativeCaret();
    const rect = caretRect(range);
    if (!rect?.height || rect.height > 100) return nativeCaret();
    const box = root.getBoundingClientRect();
    const code = node.parentElement.closest(source);
    const clip = code ? code.getBoundingClientRect() : box;
    // Match the editor font's glyph box, even on a line containing only a
    // newline or fallback CJK glyphs. The remaining leading belongs to the line.
    const height = code ? parseFloat(getComputedStyle(code).fontSize) * 1.32 : rect.height;
    const top = rect.top + (rect.height - height) / 2;
    if (rect.left < Math.max(clip.left, box.left) || rect.left >= Math.min(clip.right, box.right) ||
        top < Math.max(clip.top, box.top) || top + height > Math.min(clip.bottom, box.bottom)) return nativeCaret();

    // Clip in viewport coordinates above, then position in the document.
    // A pinch can pan WebKit's visual viewport by a fractional amount.
    // Measure both ends in the same space, even when window.scrollX/Y round.
    const origin = document.documentElement.getBoundingClientRect();
    const x = rect.left - origin.left, y = top - origin.top;

    if (last?.root !== root) {
      nativeCaret();
      resize.observe(root);
    }
    if (snap) caret.classList.remove("writer-caret-move");
    if (!last || last.x !== x || last.y !== y || last.height !== height) {
      // A Return can cross the full width of a line. Keep both axes moving
      // independently, but snap on pointer placement, scrolling and distant jumps.
      const move = !snap && last && Math.abs(y - last.y) < 48 &&
        (Math.abs(x - last.x) < 90 || (code && last.inCode));
      caret.classList.toggle("writer-caret-move", !!move);
      caret.style.left = x + "px";
      caret.style.top = y + "px";
      caret.style.height = height + "px";
      caret.hidden = false;
      blink.currentTime = 0;
      if (!last) {
        root.classList.add("writer-has-caret");
        blink.play();
      }
      last = { root, x, y, height, inCode: !!code };
    }
    snap = false;
  }

  function schedule() {
    if (!frame && !reduced.matches && !document.hidden) frame = requestAnimationFrame(draw);
  }
  function reposition() {
    snap = true;
    schedule();
  }

  document.addEventListener("selectionchange", schedule);
  document.addEventListener("input", schedule, true);
  document.addEventListener("compositionstart", nativeCaret, true);
  document.addEventListener("compositionend", reposition, true);
  // A click only changes position. Hand off to WebKit if a selection actually
  // forms, without flashing a second, differently sized caret on mouse-down.
  document.addEventListener("pointerdown", reposition, true);
  window.addEventListener("pointerup", reposition, true);
  document.addEventListener("load", reposition, true);
  window.addEventListener("scroll", reposition, { capture: true, passive: true });
  window.addEventListener("resize", reposition);
  window.visualViewport?.addEventListener("scroll", reposition);
  window.visualViewport?.addEventListener("resize", reposition);
  window.addEventListener("focus", reposition, true);
  window.addEventListener("blur", nativeCaret, true);
  document.addEventListener("visibilitychange", () => document.hidden ? nativeCaret() : reposition());
  reduced.addEventListener("change", () => reduced.matches ? nativeCaret() : reposition());
};
