// WKWebView can reveal the old caret before focus returns to a hidden window.
// Remember the reading position, not the selection. Nothing here changes the editing history.
"use strict";

window.installWriterViewport = function (area, codeSource) {
  let saved = null;
  let frame = 0;

  // An inactive window can still scroll before it leaves the current Space.
  function followScroll() {
    if (saved && !frame && !document.hidden) saved.top = saved.root.scrollTop;
  }

  function cancel() {
    saved?.root.removeEventListener("scroll", followScroll);
    if (frame) cancelAnimationFrame(frame);
    frame = 0;
    saved = null;
  }

  function remember() {
    // blur and visibilitychange can arrive in either order, even in rapid succession.
    if (frame) cancelAnimationFrame(frame);
    frame = 0;
    const root = area();
    if (!root || !root.clientHeight) return;
    if (root !== saved?.root) {
      cancel();
      saved = { root, top: root.scrollTop };
    }
    if (document.hidden) root.removeEventListener("scroll", followScroll);
    else root.addEventListener("scroll", followScroll, { passive: true });
  }

  function restore() {
    if (!saved || document.hidden || frame) return;
    const { root, top } = saved;
    if (root !== area() || !root.isConnected) return cancel();
    root.removeEventListener("scroll", followScroll);
    const apply = () => {
      if (root.clientHeight && root.scrollTop !== top) root.scrollTop = top;
    };
    apply();
    // A focus event can also precede WebKit's scroll. Check once before the next paint.
    frame = requestAnimationFrame(() => {
      apply();
      cancel();
    });
  }

  window.addEventListener("blur", remember);
  window.addEventListener("focus", restore);
  document.addEventListener("visibilitychange", () => document.hidden ? remember() : restore());
  for (const event of ["wheel", "pointerdown", "keydown", "compositionstart", "beforeinput", "drop"]) {
    window.addEventListener(event, cancel, { capture: true, passive: true });
  }

  // Hiding Markdown marks can unwrap a line after WebKit hit-tests a click.
  // Preserve only the paragraph that actually shrinks, without inserting
  // spacers or styles into the Markdown or the undo history.
  const tracked = new WeakSet();
  window.addEventListener("pointerdown", event => {
    if (event.button || event.shiftKey || event.ctrlKey || event.metaKey || event.altKey) return;
    const code = event.target.closest?.(codeSource);
    if (!code || code.classList.contains("language-mermaid") || !area()?.contains(code)) return;
    const focus = window.getSelection().focusNode;
    const active = focus?.parentElement?.closest(".vditor-ir__node--expand");
    const block = active?.closest("p, h1, h2, h3, h4, h5, h6");
    if (!block || tracked.has(block) || !area().contains(block)) return;
    const style = getComputedStyle(block), height = style.height;
    if (parseFloat(height) < parseFloat(style.lineHeight) * 1.5) return;

    const width = block.offsetWidth;
    let effect;
    const layout = new ResizeObserver(() => {
      if (!block.isConnected || block.offsetWidth !== width) release();
    });
    const edits = new MutationObserver(changes => {
      // Re-expansion, actual edits and resizing should all reflow normally.
      if (changes.some(change => change.type !== "attributes" ||
          change.target.classList.contains("vditor-ir__node--expand"))) return release();
      if (effect || active.classList.contains("vditor-ir__node--expand")) return;
      if (parseFloat(getComputedStyle(block).height) >= parseFloat(height) - 1) return release();
      effect = block.animate({ minHeight: [height, height] }, { fill: "both" });
    });
    function release() {
      effect?.cancel();
      tracked.delete(block);
      layout.disconnect();
      edits.disconnect();
    }
    tracked.add(block);
    layout.observe(block);
    edits.observe(block, { subtree: true, childList: true, characterData: true, attributeFilter: ["class"] });
  }, true);
  return cancel;
};
