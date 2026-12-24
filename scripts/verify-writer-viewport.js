// Run on a temporary long document in the debug WKWebView. Exercise both orderings of
// the scroll WebKit makes when it reveals a caret that was left near the beginning.
(() => {
  const writer = window.perlustraWriter;
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  const away = () => window.dispatchEvent(new Event("blur"));
  const back = () => window.dispatchEvent(new Event("focus"));
  const check = (ok, label) => { if (!ok) throw new Error(label + " at " + root.scrollTop); };
  async function verify() {
    const original = writer.value();
    root.scrollTop = 3200;
    check(root.scrollTop === 3200, "long document");
    away();
    root.scrollTop = 0;
    away();
    back();
    check(root.scrollTop === 3200, "early caret reveal");
    root.scrollTop = 0;
    await frame();
    check(root.scrollTop === 3200, "late caret reveal");
    root.scrollTop = 0;
    away();
    root.scrollTop = 4000;
    await frame();
    await frame();
    away();
    root.scrollTop = 0;
    back();
    await frame();
    check(root.scrollTop === 4000, "scroll in an inactive window before hiding");
    for (const event of [
      new WheelEvent("wheel", { deltaY: 90 }), new PointerEvent("pointerdown"),
      new KeyboardEvent("keydown", { key: "Home" }), new InputEvent("beforeinput", { inputType: "insertText" })
    ]) {
      root.scrollTop = 2100;
      away();
      back();
      window.dispatchEvent(event);
      root.scrollTop = 0;
      await frame();
      check(root.scrollTop === 0, event.type);
    }
    root.scrollTop = 3200;
    away();
    check(writer.find("FirstTarget", 0)[1] === 1, "search target");
    await frame();
    back();
    await frame();
    check(root.scrollTop < 200, "search while the native find bar has focus");
    writer.endSearch();
    check(writer.value() === original, "Markdown was changed");
    return "position checks passed";
  }
  verify().then(result => { window.positionResult = result; },
    error => { window.positionResult = String(error); });
  return true;
})()
