// Input-source changes can commit or cancel marked text before the next key.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const codes = () => [...root.querySelectorAll("pre.vditor-ir__marker--pre>code")];
  const selection = getSelection();
  const check = (ok, message) => { if (!ok) throw new Error(message); };
  const event = (type, options) => root.dispatchEvent(new KeyboardEvent(type, {
    key: "Enter", code: "Enter", bubbles: true, cancelable: true, ...options
  }));
  const compose = (type, data = "") => root.dispatchEvent(new CompositionEvent(type, { bubbles: true, data }));
  const newline = () => root.dispatchEvent(new InputEvent("beforeinput", {
    bubbles: true, cancelable: true, inputType: "insertParagraph"
  }));
  const enter = (options = { keyCode: 13 }) => {
    const allowed = event("keydown", options);
    event("keyup", { keyCode: 13 });
    return allowed;
  };
  const place = code => {
    const last = code.lastChild;
    selection.collapse(last, last.length - 1);
  };

  try {
    root.focus({ preventScroll: true });
    const [python, sql] = codes();
    place(python);
    const initial = python.textContent;
    compose("compositionstart");
    check(event("keydown", { keyCode: 229, isComposing: true }), "active candidate Return cancelled");
    check(!newline(), "active candidate produced a stray newline");
    compose("compositionend", "");
    event("keyup", { keyCode: 13 });
    check(python.textContent === initial, "active candidate changed code");

    compose("compositionstart");
    compose("compositionend", "");
    // A real late candidate Return uses the IME event code, even though
    // isComposing is false by the time the event reaches the page.
    check(event("keydown", { keyCode: 229 }), "candidate Return cancelled");
    check(!newline(), "candidate produced a stray newline");
    event("keyup", { keyCode: 13 });
    check(python.textContent === initial, "candidate changed code");

    // Switching sources commits/cancels without a confirming key. In the
    // same event-loop turn the next ordinary Return must work normally.
    compose("compositionstart");
    compose("compositionend", "");
    check(!enter(), "first ordinary Return swallowed after switch");
    check(python.textContent === initial.slice(0, -1) + "\n    \n", "Python indent after switch");
    check(!enter({ keyCode: 13, repeat: true }), "second Return swallowed");
    check(python.textContent === initial.slice(0, -1) + "\n    \n    \n", "second Return");

    // An interrupted composition (e.g. a source change without a matching
    // compositionend) must not leave the editor permanently in IME mode.
    compose("compositionstart");
    check(!enter(), "interrupted composition swallowed Return");
    check(python.textContent.endsWith("\n    \n    \n    \n"), "interrupted composition indent");

    place(sql);
    compose("compositionstart");
    // WebKit can replace the only trailing newline with the committed text.
    sql.firstChild.data = "你";
    selection.collapse(sql.firstChild, 1);
    root.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertFromComposition", data: "你", isComposing: true }));
    compose("compositionend", "你");
    check(sql.textContent === "你\n", "missing sentinel after composition");
    check(!enter(), "first Return in previously empty fence");
    check(sql.textContent === "你\n\n", "missing or duplicate SQL newline");
    check(!enter({ keyCode: 229 }), "idle IME Return in previously empty fence");
    check(sql.textContent === "你\n\n\n", "missing second SQL newline");
    check(perlustraWriter.value().includes("你\n\n\n"), "missing blank lines in Markdown");
    return "writer Return checks passed";
  } catch (error) { return "writer Return failed: " + error.message; }
})()
