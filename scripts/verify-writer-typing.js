// Real WKWebView. Exercise both plain text and a fence longer than the viewport.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const code = root.querySelector("pre.vditor-ir__marker--pre > code");
  const caret = document.querySelector(".writer-caret");
  const selection = getSelection();
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  const check = (ok, message) => { if (!ok) throw new Error(message); };
  const has = (group, text) => Array.from(CSS.highlights.get("perlustra-code-" + group))
    .some(range => code.contains(range.startContainer) && range.toString() === text);
  const native = () => caret.hidden && !root.classList.contains("writer-has-caret");
  const smooth = () => document.hasFocus() && !matchMedia("(prefers-reduced-motion: reduce)").matches;
  async function settle() { await frame(); await frame(); }

  async function verify() {
    root.focus({ preventScroll: true });
    const text = root.querySelector("p").firstChild;
    selection.collapse(text, 2);
    await settle();
    if (smooth()) check(!caret.hidden, "prose caret");
    check(!root.contains(caret), "caret in Markdown");
    check(has("number", "1000"), "missing first line");
    selection.extend(text, 0);
    await settle();
    check(native() && selection.focusOffset === 0 && selection.anchorOffset === 2, "backward selection");
    selection.collapse(text, 2);
    root.dispatchEvent(new CompositionEvent("compositionstart", { bubbles: true }));
    await settle();
    check(native(), "composition caret");
    root.dispatchEvent(new CompositionEvent("compositionend", { bubbles: true }));
    await settle();

    // Composition can reparse Markdown. Subsequent ordinary typing should
    // preserve the paragraph and rely on the native WebKit edit.
    const paragraph = root.querySelector("p");
    selection.collapse(paragraph.firstChild, 2);
    document.execCommand("insertText", false, "测试");
    await settle();
    check(paragraph.isConnected && paragraph.textContent === "正文测试编辑", "paragraph replaced");
    const node = code.firstChild;
    const at = node.data.lastIndexOf("1199");
    check(at >= 0, "last row");
    selection.collapse(node, at);
    root.scrollTop = root.scrollHeight;
    await settle();
    check(has("number", "1199"), "missing last line");
    check(has("keyword", "SELECT"), "keywords after scrolling");
    check(!document.querySelector(".writer-code-line"), "unexpected current-line overlay");
    if (smooth()) {
      const glyph = document.createRange();
      glyph.setStart(node, at);
      glyph.setEnd(node, at + 1);
      const height = glyph.getBoundingClientRect().height;
      const checkCaret = () => {
        const rect = selection.getRangeAt(0).getBoundingClientRect();
        const shown = caret.getBoundingClientRect();
        check(!caret.hidden && Math.abs(shown.height - height) < 1, "short code caret");
        check(Math.abs(shown.left + 1 - rect.left) < 1 &&
          Math.abs(shown.top + shown.height / 2 - rect.top - rect.height / 2) < 1, "caret drift");
      };
      checkCaret();
      code.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      await settle();
      checkCaret();
      code.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
      await settle();
      checkCaret();
    }
    root.scrollTop = 0;
    await settle();
    check(native() && has("number", "1000"), "offscreen caret or missing first row on return");
    return "writer typing checks passed";
  }
  verify().then(value => { window.typingResult = value; }, error => { window.typingResult = String(error); });
  return true;
})()
