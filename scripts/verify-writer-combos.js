// Editing history and find/replace across prose, list items, table cells
// and code that has been split into multiple text nodes by undo recording.
(() => {
  const root = document.querySelector(".vditor-ir pre.vditor-reset");
  const writer = perlustraWriter;
  const selection = getSelection();
  const check = (ok, label) => { if (!ok) throw new Error(label); };
  const code = () => root.querySelector("pre.vditor-ir__marker--pre>code");
  const original = writer.value();

  function caretIn(selector, offset) {
    const node = document.createTreeWalker(root.querySelector(selector), NodeFilter.SHOW_TEXT).nextNode();
    root.focus({ preventScroll: true });
    selection.collapse(node, offset);
  }
  function instantUndo(selector, offset, changed, label) {
    caretIn(selector, offset);
    document.execCommand("insertText", false, "新");
    const edited = writer.value();
    check(edited.includes(changed), label + " typing");
    writer.command("undo");
    check(writer.value() === original, label + " immediate undo");
    writer.command("redo");
    check(writer.value() === edited, label + " immediate redo");
    writer.command("undo");
    check(writer.value() === original, label + " second undo");
  }

  try {
    instantUndo("p", 2, "销售新数据", "prose");
    instantUndo("li", 2, "第一新项", "list");
    instantUndo("td", 1, "甲新", "table");
    // A pointer move and immediate undo must not assign the edit to
    // the newly clicked paragraph.
    caretIn("p", 2);
    document.execCommand("insertText", false, "新");
    root.querySelector("li").dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    caretIn("li", 1);
    writer.command("undo");
    check(writer.value() === original, "typing then click then undo");

    const t = code().firstChild;
    t.splitText(t.data.indexOf("NEEDLE") + 3);
    check(writer.find("NEEDLE", 0)[1] === 1, "split-node find");
    writer.replaceCurrent("NEEDLE", "TARGET");
    check(writer.value().includes("TARGET"), "split-node replace");
    writer.command("undo");
    check(writer.value() === original, "split-node undo");
    writer.command("redo");
    check(writer.value().includes("TARGET"), "split-node redo");
    writer.command("undo");
    check(writer.value() === original, "split-node second undo");

    writer.find("销售", 0);
    writer.replaceCurrent("销售", "营收");
    const replaced = writer.value();
    check(replaced.includes("营收数据"), "replace one");
    writer.command("undo");
    check(writer.value() === original, "replace one undo");
    writer.command("redo");
    check(writer.value() === replaced, "replace one redo");
    writer.command("undo");
    check(writer.value() === original, "replace one second undo");

    check(writer.find("example.invalid", 0)[1] === 0, "link target searched");
    check(writer.find("甲乙", 0)[1] === 0, "table cell boundary");
    const found = writer.find("NEEDLE", 0);
    check(found[1] === 1, "long-line find");
    setTimeout(() => {
      try {
        const r = selection.getRangeAt(0).getBoundingClientRect(), box = code().getBoundingClientRect();
        check(code().scrollLeft > 0 && r.left >= box.left && r.right <= box.right, "horizontal search result not visible");
        check(writer.replaceAll("报告", "总结") === 2, "batch count");
        const edited = writer.value();
        check(edited.includes("销售数据总结") && edited.includes("[总结](https://example.invalid/报告)"), "batch content and link");
        writer.command("undo");
        check(writer.value() === original, "batch undo");
        writer.command("redo");
        check(writer.value() === edited, "batch redo");
        window.combosResult = "writer combo checks passed";
      } catch (error) { window.combosResult = String(error); }
    }, 180);
  } catch (error) { window.combosResult = String(error); }
  return true;
})()
