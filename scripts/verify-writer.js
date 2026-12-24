// Executed inside the debug app's WKWebView on an isolated Markdown document.
(() => {
  const writer = window.perlustraWriter;
  const check = (condition, step) => { if (!condition) throw new Error(step); };
  try {
    const original = writer.value();
    check(writer.find("*", 0)[1] === 1, "asterisk count");
    check(writer.find("。", 0)[1] === 1, "Unicode offsets");
    check(writer.replaceAll("*", "×") === 1, "replace count");
    check(writer.value() === original.replace("1 * 2", "1 × 2"), "formatting and caret");
    writer.command("undo");
    check(writer.value() === original, "undo replacement");
    writer.command("redo");
    check(writer.value().includes("1 × 2"), "redo replacement");
    check(writer.replaceAll("", "bad") === 0 && writer.replaceAll("|", "bad") === 0, "table separators");
    check(writer.replaceAll("sales", "GMV") === 4, "body, label, code and cell");
    check(writer.value().includes("[GMV](https://example.invalid/sales)"), "link target");

    // WebKit can send compositionend before the Return that accepts the candidate.
    // Input events target the editing host. An empty composition must keep the same code node.
    const code = document.querySelector(".vditor-ir__marker--pre code");
    const host = code.closest("[contenteditable=true]");
    host.focus();
    window.getSelection().collapse(code.firstChild, 1);
    const send = event => host.dispatchEvent(event);
    const options = { bubbles: true, cancelable: true };
    const paragraph = () => new InputEvent("beforeinput", { ...options, inputType: "insertParagraph" });
    const enter = type => new KeyboardEvent(type, { ...options, key: "Enter", code: "Enter", keyCode: type === "keydown" ? 229 : 13 });
    send(new CompositionEvent("compositionstart", options));
    send(new CompositionEvent("compositionend", options));
    check(code.isConnected, "cancel replaced code");
    check(send(enter("keydown")), "candidate confirmation");
    check(!send(paragraph()), "stray line break");
    send(enter("keyup"));
    check(send(paragraph()), "subsequent line break");

    const table = () => document.querySelector('table[data-type="table"]');
    const shape = () => [table()?.rows.length, table()?.rows[0].cells.length].join("x");
    const edit = action => {
      table().querySelector("td").dispatchEvent(new MouseEvent("contextmenu", options));
      document.querySelector('[data-table-edit="' + action + '"]').click();
    };
    check(shape() === "2x2", "initial table");
    edit("row-after");
    check(shape() === "3x2", "insert row");
    edit("column-after");
    check(shape() === "3x3", "insert column");
    edit("table-delete");
    check(!table(), "delete table");
    writer.command("undo");
    check(shape() === "3x3", "undo table deletion");
    return "writer checks passed";
  } catch (error) {
    return "writer check failed at " + error.message;
  }
})()
