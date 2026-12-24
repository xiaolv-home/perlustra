// Reproduce WebKit's line-end ambiguity in a real editing surface. Check
// logical offsets, layout and both the native and drawn caret positions.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const codes = [...root.querySelectorAll("pre.vditor-ir__marker--pre>code")];
  const selection = getSelection();
  const caret = document.querySelector(".writer-caret");
  const check = (ok, label) => { if (!ok) throw new Error(label); };
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  let count = 0;

  function place(code, offset, preferLeft = false) {
    for (const node of code.childNodes) {
      if (offset < node.length || (preferLeft && offset === node.length)) {
        selection.collapse(node, offset);
        return;
      }
      offset -= node.length;
    }
    selection.collapse(code.lastChild, code.lastChild.length);
  }
  function offsetOf(code) {
    const range = selection.getRangeAt(0).cloneRange();
    range.setStart(code, 0);
    return range.toString().length;
  }
  function key(name, shiftKey = false) {
    const send = type => root.dispatchEvent(new KeyboardEvent(type, {
      key: name, code: name, shiftKey, bubbles: true, cancelable: true
    }));
    const allowed = send("keydown");
    if (allowed && name === "Backspace") document.execCommand("delete", false);
    else check(!allowed, "unhandled " + name);
    send("keyup");
  }
  async function verifyPosition(code, expected, offset, label) {
    check(code.isConnected && code.textContent === expected, label + " text");
    check(selection.isCollapsed && code.contains(selection.focusNode) && offsetOf(code) === offset, label + " offset");
    const style = getComputedStyle(code);
    const row = expected.slice(0, offset).split("\n").length - 1;
    const lineHeight = parseFloat(style.lineHeight);
    const box = code.getBoundingClientRect();
    const rowCenter = box.top + parseFloat(style.paddingTop) + (row + .5) * lineHeight;
    if (rowCenter > root.getBoundingClientRect().bottom - 35 || rowCenter < 35) {
      root.scrollTop += rowCenter - root.clientHeight * .6;
    }
    await frame();
    await frame();
    const center = code.getBoundingClientRect().top + parseFloat(style.paddingTop) + (row + .5) * lineHeight;
    const native = selection.getRangeAt(0).getBoundingClientRect();
    check(Math.abs(native.top + native.height / 2 - center) < 4, label + " native caret row");
    if (expected[offset - 1] === "\n") {
      const left = code.getBoundingClientRect().left + parseFloat(style.paddingLeft) - code.scrollLeft;
      check(Math.abs(native.left - left) < 1, label + " native line start");
    }
    if (!matchMedia("(prefers-reduced-motion: reduce)").matches) {
      const origin = document.documentElement.getBoundingClientRect();
      check(!caret.hidden && Math.abs(parseFloat(caret.style.top) + origin.top +
        parseFloat(caret.style.height) / 2 - center) < 4, label + " drawn caret row");
      check(Math.abs(parseFloat(caret.style.left) + origin.left - native.left) < 1, label + " drawn caret column");
    }
    count++;
  }

  async function verify() {
    root.focus({ preventScroll: true });
    await document.fonts.ready;
    const [short, indented, wide, empty] = codes;
    const original = short.textContent;
    place(short, original.length - 1);
    for (let i = 1; i <= 5; i++) {
      key("Enter");
      await verifyPosition(short, original + "\n".repeat(i), original.length - 1 + i, "Return " + i);
      // Simulate the text-node shapes left by Vditor's undo markers:
      // several empty siblings immediately before the next line.
      const marker = document.createTextNode("");
      selection.getRangeAt(0).cloneRange().insertNode(marker);
      marker.after(document.createTextNode(""), document.createTextNode(""));
      place(short, original.length - 1 + i, true);
      await verifyPosition(short, original + "\n".repeat(i), original.length - 1 + i, "split " + i);
    }
    // Native WebKit may consume the trailing newline while typing.
    document.execCommand("insertText", false, "x");
    await verifyPosition(short, original + "\n".repeat(4) + "x\n", original.length + 5, "native character");
    document.execCommand("delete", false);
    await verifyPosition(short, original + "\n".repeat(5), original.length + 4, "native delete");
    place(short, short.textContent.length); // after the hidden sentinel
    key("Enter");
    await verifyPosition(short, original + "\n".repeat(6), original.length + 5, "sentinel boundary");
    key("Backspace"); // native fallback for removing a newline
    await verifyPosition(short, original + "\n".repeat(5), original.length + 4, "remove newline");

    const before = indented.textContent;
    const at = before.indexOf("\n");
    place(indented, at);
    key("Enter");
    await verifyPosition(indented, before.slice(0, at) + "\n    " + before.slice(at), at + 5, "Python indent");

    const sql = wide.textContent;
    check(wide.scrollWidth > wide.clientWidth, "wide fixture");
    place(wide, sql.length - 1);
    wide.scrollLeft = wide.scrollWidth;
    key("Enter");
    await verifyPosition(wide, sql.slice(0, -1) + "\n  \n", sql.length + 2, "SQL indent after horizontal scroll");

    place(empty, 0);
    key("Enter");
    await verifyPosition(empty, "\n\n", 1, "empty code Return");
    document.execCommand("insertText", false, "中文");
    await verifyPosition(empty, "\n中文\n", 3, "empty code typing");
    key("Enter");
    await verifyPosition(empty, "\n中文\n\n", 4, "CJK line end");
    key("(");
    key(")");
    await verifyPosition(empty, "\n中文\n()\n", 6, "paired punctuation");
    check(root.querySelector("p").textContent === "正文。", "following prose");
    return "line-end checks passed (" + count + ")";
  }
  Object.defineProperty(document, "hasFocus", { value: () => true, configurable: true });
  verify().then(result => { window.lineEndResult = result; }, error => { window.lineEndResult = String(error); })
    .finally(() => { delete document.hasFocus; });
  return true;
})()
