// WKWebView: collapsing the previous paragraph must not move a code click.
// Use a narrow column so the punctuation around the bold word adds one line.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const strong = root.querySelector("strong");
  const marks = strong.closest(".vditor-ir__node");
  const paragraph = strong.closest("p");
  const code = root.querySelector("pre.vditor-ir__marker--pre > code");
  const after = code.closest('[data-type="code-block"]').nextElementSibling;
  const selection = getSelection();
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  const top = element => element.getBoundingClientRect().top;
  const check = (ok, message) => { if (!ok) throw new Error(message); };

  async function verify() {
    const original = perlustraWriter.value();
    root.focus({ preventScroll: true });
    const sheet = document.head.appendChild(document.createElement("style"));
    sheet.textContent = ".vditor-ir pre.vditor-reset > p:first-child { width: 5em; }";
    const baseline = top(code);
    selection.collapse(strong.firstChild, 1);
    marks.classList.add("vditor-ir__node--expand");
    const start = top(code), end = top(after);
    check(start > baseline + 10, "fixture must wrap");
    code.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    selection.collapse(code.firstChild, 1);
    marks.classList.remove("vditor-ir__node--expand");
    code.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
    await frame();
    check(top(code) === start && top(after) === end, "moved on entry");
    selection.collapse(after.firstChild, 1);
    await frame();
    check(top(after) === end, "moved on leaving code");
    sheet.remove();
    await frame();
    await frame();
    check(top(code) === baseline && !paragraph.getAnimations().length, "stale height after resizing");
    check(perlustraWriter.value() === original, "click changed Markdown");

    // Several edits in an unlabelled fence: the document updates immediately, the next
    // colour pass must use the last edit, and other tokens keep their colour.
    const has = (group, text) => Array.from(CSS.highlights.get("perlustra-code-" + group))
      .some(range => code.contains(range.startContainer) && range.toString() === text);
    selection.collapse(code.firstChild, code.textContent.indexOf("100") + 3);
    const detect = hljs.highlightAuto;
    let passes = 0;
    hljs.highlightAuto = (...args) => { passes++; return detect(...args); };
    try {
      for (const digit of "23") {
        document.execCommand("insertText", false, digit);
        // Recording the undo position splits the text at a temporary marker.
        const marker = document.createElement("span");
        marker.className = "vditor-wbr";
        selection.getRangeAt(0).cloneRange().insertNode(marker);
        marker.remove();
        await Promise.resolve();
        check(has("keyword", "SELECT"), "lost colours during edit");
      }
      check(perlustraWriter.value().includes("10023"), "stale document");
      await new Promise(resolve => setTimeout(resolve, 100));
      check(passes === 1, "expected a single language detection, got " + passes);
    } finally {
      hljs.highlightAuto = detect;
    }
    check(has("number", "10023"), "stale highlight");
    return "code entry checks passed";
  }
  verify().then(value => { window.entryResult = value; }, error => { window.entryResult = String(error); });
  return true;
})()
