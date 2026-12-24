// Replay WebKit's marked-text sequence on a wide fence with a heading below it.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const source = () => root.querySelector("pre.vditor-ir__marker--pre > code");
  const code = source();
  const selection = getSelection();
  const check = (ok, label) => { if (!ok) throw new Error(label); };
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  const positions = () => {
    const heading = root.querySelector("h1");
    const top = el => el.getBoundingClientRect().top;
    return [root.scrollTop, top(heading), top(heading.nextElementSibling)];
  };

  async function verify() {
    root.focus({ preventScroll: true });
    const text = code.firstChild;
    const offset = text.data.indexOf("中文") + 2;
    selection.collapse(text, offset);
    await frame();
    check(offset > 1 && code.scrollWidth > code.clientWidth, "IME fixture");
    const start = positions();
    const stable = label => check(positions().every((v, i) => Math.abs(v - start[i]) < 1), label);
    const compose = (type, data) => root.dispatchEvent(new CompositionEvent(type, { bubbles: true, data }));
    let length = 0;
    function replace(inputType, data) {
      text.replaceData(offset, length, data);
      length = data.length;
      selection.collapse(text, offset + length);
      root.dispatchEvent(new InputEvent("input", { bubbles: true, isComposing: true, inputType, data }));
    }

    for (const result of ["", "是"]) {
      compose("compositionstart", "");
      for (const part of ["s", "shi"]) {
        compose("compositionupdate", part);
        replace("insertCompositionText", part);
        await frame();
        stable("moved during preedit");
      }
      replace("deleteCompositionText", "");
      if (result) replace("insertFromComposition", result);
      compose("compositionend", result);
      check(source() === code && code.contains(selection.focusNode), "composition replaced code or caret");
      stable("moved on compositionend");
      await frame();
      stable("moved after compositionend");
    }
    check(perlustraWriter.value().includes("中文是\n"), "wrong commit");
    for (const command of ["undo", "redo"]) {
      perlustraWriter.command(command);
      await frame();
      stable("moved on " + command);
      check(source().textContent.endsWith(command === "undo" ? "中文\n" : "中文是\n"), command);
    }
    return "code IME checks passed";
  }
  verify().then(result => { window.imeResult = result; }, error => { window.imeResult = String(error); });
  return true;
})()
