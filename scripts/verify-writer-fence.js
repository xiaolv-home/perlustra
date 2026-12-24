// Plain caret placements never move the heading or body below either fence.
// Exercise WebKit's actual layout, including the interval before mouse-up.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const [python, sql] = root.querySelectorAll("pre.vditor-ir__marker--pre > code");
  const heading = root.querySelectorAll("h1")[1];
  const paragraph = heading.nextElementSibling;
  const after = sql.closest('[data-type="code-block"]').nextElementSibling;
  const selection = getSelection();
  const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
  const check = (ok, message) => { if (!ok) throw new Error(message); };
  const top = el => el.getBoundingClientRect().top;
  const positions = () => [root.scrollTop, top(heading), top(paragraph), top(after)];
  const key = (key, shiftKey = false) => {
    const send = type => root.dispatchEvent(new KeyboardEvent(type, {
      key, code: key, bubbles: true, cancelable: true, shiftKey
    }));
    check(!send("keydown"), "unhandled " + key);
    send("keyup");
  };

  async function verify() {
    root.focus({ preventScroll: true });
    await document.fonts.ready;
    const original = perlustraWriter.value();
    const initial = positions();
    for (const code of [python, sql]) {
      const block = code.closest('[data-type="code-block"]');
      const height = el => el.getBoundingClientRect().height;
      check(Math.abs(height(block) - height(code)) < 0.5, "extra space before first click");
    }
    const stable = label => check(positions().every((n, i) => n === initial[i]), label);
    const click = async (code, offset, during) => {
      code.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      selection.collapse(code.firstChild, offset);
      during?.();
      await frame();
      stable("moved on pointerdown");
      code.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
      code.dispatchEvent(new MouseEvent("click", { bubbles: true, detail: 1 }));
      await frame();
      stable("moved on click");
      check(selection.focusNode === code.firstChild && selection.focusOffset === offset, "caret moved");
    };
    selection.collapse(paragraph.firstChild, 1);
    await click(sql, 1);
    await click(python, 2);
    await click(python, 5);
    await click(sql, 4);
    // Saving the previous caret can split the text node even though
    // the document did not change. A subsequent click must stay put.
    await click(python, 8, () => {
      const marker = document.createElement("span");
      marker.className = "vditor-wbr";
      const point = document.createRange();
      point.setStart(sql.firstChild, 2);
      point.collapse(true);
      point.insertNode(marker);
      marker.remove();
    });
    check(perlustraWriter.value() === original, "click changed Markdown");
    const height = parseFloat(getComputedStyle(python).lineHeight);
    key("Enter");
    await frame();
    check(Math.abs(top(heading) - initial[1] - height) < 1, "Return must add one line");
    check(python.textContent === "if good:\n    \n", "Python indentation");
    key("(");
    key("Backspace");
    check(python.textContent === "if good:\n    \n", "paired delete");
    key("Backspace");
    key("Tab");
    key("Tab", true);
    check(python.textContent === "if good:\n\n", "outdent");
    key("Tab");
    key("[");
    key("]");
    check(python.textContent === "if good:\n    []\n", "closing bracket duplicated");
    sql.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    selection.collapse(sql.lastChild, sql.lastChild.length - 1);
    sql.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
    key("(");
    key("Enter");
    check(sql.textContent === "SELECT(\n  \n)\n", "SQL indentation");
    perlustraWriter.command("undo");
    check(perlustraWriter.value().includes("    []") && !perlustraWriter.value().includes("SELECT("),
      "immediate undo crossed fences");
    perlustraWriter.command("redo");
    check(perlustraWriter.value().includes("SELECT(\n  \n)"), "redo");
    // WebKit can replace the placeholder newline with the first typed
    // character. Recreate that exact DOM state at the end of the fixture.
    const blank = root.querySelectorAll("pre.vditor-ir__marker--pre > code")[2];
    blank.textContent = "print(1)";
    selection.collapse(blank.firstChild, 8);
    const start = blank.getBoundingClientRect().height;
    key("Enter");
    await frame();
    check(blank.textContent === "print(1)\n\n" &&
      Math.abs(blank.getBoundingClientRect().height - start - height) < 1, "Return in new fence");
    check(document.execCommand("delete"), "Backspace in new fence");
    check(blank.textContent.replace(/\n$/, "") === "print(1)", "Backspace lost previous character");
    return "fence checks passed";
  }
  verify().then(value => { window.fenceResult = value; }, error => { window.fenceResult = String(error); });
  return true;
})()
