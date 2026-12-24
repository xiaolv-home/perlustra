// Run in a magnified WKWebView. Page panning, editor scrolling and code
// scrolling are independent, even though all three affect the on-screen caret.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const code = root.querySelector("pre.vditor-ir__marker--pre > code");
  const caret = document.querySelector(".writer-caret");
  const selection = getSelection();
  const check = (ok, step) => { if (!ok) throw new Error(step); };
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  async function aligned(label) {
    await frame();
    await frame();
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
      check(caret.hidden && !root.classList.contains("writer-has-caret"), "native caret");
      return;
    }
    const insertion = selection.getRangeAt(0).getBoundingClientRect();
    const shown = caret.getBoundingClientRect();
    check(!caret.hidden && Math.abs(shown.left + shown.width / 2 - insertion.left) < 1 &&
      Math.abs(shown.top + shown.height / 2 - insertion.top - insertion.height / 2) < 1, label);
  }
  async function verify() {
    check(visualViewport.scale > 1, "missing magnification");
    root.focus({ preventScroll: true });
    selection.collapse(code.firstChild, code.textContent.indexOf("中文是") + 3);
    window.scrollTo(17, 11);
    await aligned("caret after panning");
    check(visualViewport.pageLeft > 5 && visualViewport.pageTop > 5, "missing pan");
    code.scrollLeft = 24;
    window.scrollTo(9, 20);
    await aligned("caret after horizontal scroll");
    check(code.scrollLeft > 0, "missing code scroll");
    document.execCommand("insertText", false, "字");
    check(code.textContent.endsWith("中文是字\n"), "wrong insertion point");
    await new Promise(resolve => setTimeout(resolve, 90));
    await aligned("caret after typing");
    return "magnified caret checks passed";
  }
  // A background snapshot window does not have system focus. Exercise the
  // drawn caret without stealing focus from the foreground application.
  Object.defineProperty(document, "hasFocus", { value: () => true, configurable: true });
  verify().then(result => { window.caretResult = result; }, error => { window.caretResult = String(error); })
    .finally(() => { delete document.hasFocus; });
  return true;
})()
