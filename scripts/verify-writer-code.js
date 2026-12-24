// Exercise the real instant-render editor in a long document with text below the fence.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const code = () => root.querySelector("pre.vditor-ir__marker--pre > code");
  const selection = window.getSelection();
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  const check = (ok, label) => { if (!ok) throw new Error(label + " at " + root.scrollTop); };
  const bottom = () => root.getBoundingClientRect().bottom;
  const caret = () => selection.getRangeAt(0).getBoundingClientRect();
  const hasInk = () => Array.from(CSS.highlights.get("perlustra-code-string") || [])
    .some(range => code().contains(range.startContainer) && range.toString().includes("区域"));
  const press = async (key, name) => {
    const send = type => root.dispatchEvent(new KeyboardEvent(type, { key, code: name, bubbles: true, cancelable: true }));
    if (send("keydown") && key !== "Enter") document.execCommand("insertText", false, key);
    send("keyup");
    await new Promise(resolve => setTimeout(resolve, 0));
    await frame();
    check(hasInk(), "highlight missing in first frame after " + key);
    await frame();
  };
  async function verify() {
    root.focus({ preventScroll: true });
    check(hasInk(), "first paint");
    const text = code().firstChild;
    // A backwards selection must remain backwards when the arrow is released.
    const offset = text.data.indexOf("if is_") + "if is_".length;
    selection.collapse(text, offset);
    const left = type => root.dispatchEvent(new KeyboardEvent(type, {
      key: "ArrowLeft", code: "ArrowLeft", shiftKey: true, bubbles: true, cancelable: true
    }));
    left("keydown");
    selection.extend(text, offset - 2);
    left("keyup");
    check(selection.focusOffset === offset - 2 && selection.anchorOffset === offset, "selection reversed");
    selection.collapse(text, offset);
    root.scrollTop += caret().bottom - bottom() + 110;
    await frame();
    await frame();
    const top = code().getBoundingClientRect().top;
    check(top < 0 && root.scrollTop > 0 && code().scrollWidth > code().clientWidth, "fixture");
    for (const key of ["o", "k", ":"]) {
      await press(key, key === ":" ? "Semicolon" : "Key" + key.toUpperCase());
      check(Math.abs(code().getBoundingClientRect().top - top) < 1, "code moved while typing");
    }
    root.scrollTop += caret().bottom - bottom() + 5;
    await frame();
    const start = root.scrollTop;
    const height = parseFloat(getComputedStyle(code()).lineHeight);
    for (let i = 0; i < 3; i++) {
      const previous = root.scrollTop;
      await press("Enter", "Enter");
      check(caret().bottom <= bottom() + 1, "new line below viewport");
      check(root.scrollTop >= previous && root.scrollTop - previous < height * 2, "page jumped on Return");
    }
    check(root.scrollTop > start, "new lines not revealed");
    const visible = root.scrollTop;
    await press("x", "KeyX");
    check(Math.abs(root.scrollTop - visible) < 1, "page recentred after Return");
    check(/if is_ok:\n *\n *\n    x\nprint\(21\)/.test(code().textContent), "indentation or content");
    // Vditor normally trims trailing whitespace when deciding whether to exit.
    const last = code().lastChild;
    selection.collapse(last, last.length - 1);
    await press("Enter", "Enter");
    const prefix = selection.getRangeAt(0).cloneRange();
    prefix.setStart(code(), 0);
    check(code().textContent.endsWith("\n\n") &&
      prefix.toString().length === code().textContent.length - 1, "trailing empty line");
    // A direct edit can leave a single text node or an undo marker split.
    let node = code().firstChild, end = code().textContent.length - 2;
    while (end > node.length) { end -= node.length; node = node.nextSibling; }
    selection.collapse(node, end);
    const move = type => root.dispatchEvent(new KeyboardEvent(type, {
      key: "ArrowDown", code: "ArrowDown", bubbles: true, cancelable: true
    }));
    check(move("keydown") && code().contains(selection.focusNode), "exited before blank line");
    move("keyup");
    return "code position checks passed";
  }
  verify().then(result => { window.codePositionResult = result; },
    error => { window.codePositionResult = String(error); });
  return true;
})()
