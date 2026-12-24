// Key commands for the visible, plain-text source of an IR code fence.
// WebKit still handles ordinary text, IME, selection, clipboard and drag/drop.
"use strict";

window.installWriterFence = function ({ source, ir, composing, prepareUndo, reveal }) {
  const pairs = new Map([["(", ")"], ["[", "]"], ["{", "}"], ['"', '"'], ["'", "'"]]);
  const closing = new Set(pairs.values());
  const commands = new Set(["Enter", "Tab", "Backspace", ...pairs.keys(), ...closing]);

  // Undo markers can split a line across several adjacent text nodes. Keep
  // positions relative to the code, even if recording undo splits it again.
  function point(code, offset) {
    for (const node of code.childNodes) {
      // Prefer the beginning of the next nonempty node at a boundary.
      // WebKit positions the end of a text node ending in a newline on
      // the previous line, even when the logical offset is the same.
      if (offset < node.length) return [node, offset];
      offset -= node.length;
    }
    return [code.lastChild, code.lastChild.length];
  }

  function edit(event, text, from, to, unit) {
    const { key, shiftKey } = event;
    const before = text.slice(text.lastIndexOf("\n", from - 1) + 1, from);
    const left = text[from - 1], right = text[to];
    const empty = from === to;
    const insert = (value, caret = from + value.length) => ({ from, to, value, anchor: caret, head: caret });

    if (key === "Enter") {
      if (shiftKey) return insert("\n");
      const indent = before.match(/^[ \t]*/)[0];
      const deeper = /[:{[(]\s*$/.test(before);
      const next = "\n" + indent + (deeper ? unit : "");
      if (deeper && pairs.get(left) === right && right) return insert(next + "\n" + indent, from + next.length);
      return insert(next);
    }

    if (key === "Tab") {
      if (empty && !shiftKey) return insert(unit);
      const start = from - before.length;
      const end = to > from && text[to - 1] === "\n" ? to - 1 : to;
      const last = text.indexOf("\n", end);
      const stop = last < 0 ? text.length : last;
      const lines = text.slice(start, stop).split("\n");
      const changed = lines.map(line => shiftKey ? line.replace(/^(\t| +)/, ws => ws.slice(unit.length)) : unit + line);
      const value = changed.join("\n");
      const anchor = Math.max(start, from + changed[0].length - lines[0].length);
      const head = Math.max(anchor, to + value.length - (stop - start));
      return { from: start, to: stop, value, anchor, head };
    }

    if (key === "Backspace" && empty) {
      if (right && pairs.get(left) === right) return { from: from - 1, to: to + 1, value: "", anchor: from - 1, head: from - 1 };
      if (/^ +$/.test(before)) {
        const start = from - (before.length % unit.length || unit.length);
        return { from: start, to, value: "", anchor: start, head: start };
      }
    }

    if (empty && closing.has(key) && right === key) return { move: from + 1 };
    const close = pairs.get(key);
    if (!close) return;
    if (!empty) {
      const value = key + text.slice(from, to) + close;
      return { from, to, value, anchor: from + 1, head: to + 1 };
    }
    if (right && !/[\s,;:)\]}]/.test(right)) return;
    if (key === close && left && /[\p{L}\p{N}_\\]/u.test(left)) return;
    return insert(key + close, from + 1);
  }

  return function handle(event) {
    if (!commands.has(event.key) || event.metaKey || event.altKey || event.ctrlKey ||
        composing() || event.isComposing || event.target !== ir()?.element) return false;
    const selection = window.getSelection();
    if (!selection.rangeCount) return false;
    const range = selection.getRangeAt(0);
    const startNode = range.startContainer;
    const code = (startNode.nodeType === Node.TEXT_NODE ? startNode.parentElement : startNode)?.closest(source);
    if (!code || !code.contains(range.endContainer) || code.classList.contains("language-mermaid") ||
        !code.firstChild || code.childElementCount) return false;
    const prefix = range.cloneRange();
    prefix.setStart(code, 0);
    prefix.setEnd(range.startContainer, range.startOffset);
    // Lute keeps one trailing newline outside the editable content. A
    // click or selection can include it; editing must stop before it.
    const raw = code.textContent;
    const text = raw.replace(/\n$/, "");
    const startOffset = prefix.toString().length;
    const from = Math.min(startOffset, text.length);
    const to = Math.min(startOffset + range.toString().length, text.length);
    const unit = code.classList.contains("language-sql") ? "  " : "    ";
    const change = edit(event, text, from, to, unit);
    if (!change) return false;
    const backward = !selection.isCollapsed && selection.focusNode === range.startContainer &&
      selection.focusOffset === range.startOffset;
    event.preventDefault();
    event.stopImmediatePropagation();
    if (change.move != null) {
      selection.collapse(...point(code, change.move));
    } else if (text.slice(change.from, change.to) !== change.value) {
      prepareUndo(event);
      const [a, start] = point(code, change.from), [b, end] = point(code, change.to);
      // WebKit may consume the sentinel on the first keystroke in an
      // empty block. Without it, Return at the end has no visible new line
      // and Backspace deletes the last character of the previous line.
      const restoreEnd = change.to === raw.length;
      const replacement = change.value + (restoreEnd ? "\n" : "");
      if (a === b) a.replaceData(start, end - start, replacement);
      else {
        const target = document.createRange();
        target.setStart(a, start);
        target.setEnd(b, end);
        target.deleteContents();
        a.insertData(start, replacement);
      }
      const anchor = point(code, change.anchor), head = point(code, change.head);
      if (backward) selection.setBaseAndExtent(...head, ...anchor);
      else selection.setBaseAndExtent(...anchor, ...head);
      // The edit is already in the source. Run the normal pending-change
      // and undo path once, without reparsing the fence or a second indent.
      ir().preventInput = true;
      ir().element.dispatchEvent(new InputEvent("input", {
        bubbles: true, inputType: change.value ? "insertText" : "deleteContentBackward", data: change.value
      }));
    }
    if (selection.isCollapsed) reveal(code, selection.getRangeAt(0));
    return true;
  };
};
