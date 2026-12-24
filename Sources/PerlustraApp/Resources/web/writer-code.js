// Editing and syntax colours for the visible source of instant-render code blocks.
"use strict";

window.installWriterCode = function ({ source, ir, composing }) {
  // highlight.js's token names, grouped into the colours the theme has.
  const CODE_GROUPS = {
    keyword: "keyword", "selector-tag": "keyword", tag: "keyword", name: "keyword", section: "keyword", operator: "keyword",
    string: "string", regexp: "string", addition: "string", "attr-value": "string",
    number: "number", literal: "number", symbol: "number", variable: "number",
    comment: "comment", quote: "comment",
    title: "title", "selector-id": "title", "selector-class": "title",
    type: "type", built_in: "type",
    meta: "meta", attr: "meta", attribute: "meta", property: "meta", deletion: "meta"
  };
  // What a block with no language is tried as. A short list guesses better than all of them.
  const AUTO_LANGUAGES = ["sql", "python", "bash", "shell", "json", "javascript", "typescript", "java", "go", "rust", "cpp", "c", "yaml", "xml", "css", "ini", "diff"];

  function tokensOf(text, language) {
    let result;
    try {
      if (language && hljs.getLanguage(language)) {
        result = hljs.highlight(text, { language, ignoreIllegals: true });
      } else if (!language && text.length < 20000) {
        const guess = hljs.highlightAuto(text, AUTO_LANGUAGES.filter((l) => hljs.getLanguage(l)));
        if (guess.relevance >= 3) result = guess;
      }
    } catch { return []; }
    if (!result) return [];
    const tokens = [];
    // Read the bundled highlighter's token tree directly. Parsing the rendered HTML
    // into hundreds of temporary spans per keypress adds work to the input thread.
    let at = 0;
    function walk(node, group) {
      if (typeof node === "string") {
        if (group && node.length) tokens.push({ start: at, end: at + node.length, group });
        at += node.length;
        return;
      }
      const nested = CODE_GROUPS[node.scope?.split(".")[0]] || group;
      for (const child of node.children) walk(child, nested);
    }
    const tree = result._emitter?.rootNode;
    if (tree?.children) {
      walk(tree);
      if (at === text.length) return tokens;
      tokens.length = 0;
      at = 0;
    }
    // Compatibility with highlighters that only provide HTML.
    const holder = document.createElement("template");
    holder.innerHTML = result.value;
    const walker = document.createTreeWalker(holder.content, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const node = walker.currentNode;
      let group;
      for (let el = node.parentElement; el && !group; el = el.parentElement) {
        const name = Array.from(el.classList).find(c => c.startsWith("hljs-"));
        if (name) group = CODE_GROUPS[name.slice(5)];
      }
      walk(node.data, group);
    }
    return tokens;
  }

  // Keep live ranges for untouched blocks. Replacing them on every keystroke is
  // expensive in long documents, and a delayed refresh can paint an uncoloured frame.
  const colors = new Map();
  const painted = new Map();
  const longBlocks = new Set();

  // Native character edits move existing Highlight ranges with the text.
  // Coalesce expensive parses without clearing colours or delaying the edit.
  // A fixed deadline also updates colours during sustained typing.
  const pending = new Map();
  function cancelPaint(code) {
    if (!pending.has(code)) return;
    clearTimeout(pending.get(code));
    pending.delete(code);
  }

  function updateBlock(code, textOnly) {
    const previous = painted.get(code);
    if (!textOnly || !previous || (previous.language && previous.text.length < 2048 && !longBlocks.has(code))) {
      paintBlock(code);
      return;
    }
    if (pending.has(code)) return;
    pending.set(code, setTimeout(() => {
      pending.delete(code);
      if (ir()?.element.contains(code)) paintBlock(code);
    }, 64));
  }

  function clearBlock(code) {
    cancelPaint(code);
    for (const [range, group] of painted.get(code)?.ranges || []) colors.get(group).delete(range);
    painted.delete(code);
    longBlocks.delete(code);
  }

  // Large blocks are parsed as a whole (multiline strings and comments matter), but
  // WebKit only needs live ranges around the viewport. Code lines never soft-wrap.
  function visibleTokens(code, text, tokens) {
    if (tokens.length < 300) {
      longBlocks.delete(code);
      return tokens;
    }
    longBlocks.add(code);
    const box = code.getBoundingClientRect();
    const style = getComputedStyle(code);
    const height = parseFloat(style.lineHeight);
    if (!box.height || !height) return tokens;
    const top = box.top + parseFloat(style.paddingTop);
    const first = Math.max(0, Math.floor(-top / height) - 6);
    const last = Math.ceil((window.innerHeight - top) / height) + 6;
    if (last <= 0 || box.bottom < -6 * height) return [];
    let start = 0, end = 0;
    for (let line = 0; line < last; line++) {
      if (line === first) start = end;
      const newline = text.indexOf("\n", end);
      if (newline < 0) { end = text.length; break; }
      end = newline + 1;
    }
    return tokens.filter(token => token.end > start && token.start < end);
  }

  function paintBlock(code, viewportOnly = false) {
    const previous = painted.get(code);
    const language = (/language-([\w+#-]+)/.exec(code.className) || [])[1] || "";
    if (language === "mermaid") return clearBlock(code);
    if (viewportOnly && previous && previous.top === code.getBoundingClientRect().top &&
        previous.height === window.innerHeight && previous.blockHeight === code.offsetHeight) return;
    cancelPaint(code);
    const nodes = [];
    const walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) nodes.push(walker.currentNode);
    const text = nodes.map(n => n.data).join("");
    // Vditor may split a text node to record a caret for undo without changing the code.
    const tokens = previous?.language === language && previous.text === text
      ? previous.tokens : tokensOf(text, language.toLowerCase());
    // Live ranges already track insertions and deletions. Reconcile by actual
    // boundaries, so a single new token doesn't invalidate the rest of the block.
    const old = previous?.ranges || new Map();
    const starts = new Map();
    for (const range of old.keys()) starts.set(range.startOffset, range);
    const ranges = new Map();
    let index = 0, passed = 0;
    for (const token of visibleTokens(code, text, tokens)) {
      while (index < nodes.length && passed + nodes[index].length <= token.start) passed += nodes[index++].length;
      if (index >= nodes.length) break;
      let endIndex = index, endPassed = passed;
      while (endIndex < nodes.length - 1 && endPassed + nodes[endIndex].length < token.end) endPassed += nodes[endIndex++].length;
      const start = token.start - passed, end = token.end - endPassed;
      let range = starts.get(start);
      if (range && old.get(range) === token.group && range.startContainer === nodes[index] &&
          range.endContainer === nodes[endIndex] && range.endOffset === end) {
        old.delete(range);
      } else {
        range = document.createRange();
        range.setStart(nodes[index], start);
        range.setEnd(nodes[endIndex], end);
        colors.get(token.group).add(range);
      }
      ranges.set(range, token.group);
    }
    for (const [range, group] of old) colors.get(group).delete(range);
    const state = { language, text, tokens, ranges };
    if (longBlocks.has(code)) {
      state.top = code.getBoundingClientRect().top;
      state.height = window.innerHeight;
      state.blockHeight = code.offsetHeight;
    }
    painted.set(code, state);
  }

  let viewportFrame = 0;
  function updateViewport() {
    if (!longBlocks.size || viewportFrame) return;
    viewportFrame = requestAnimationFrame(() => {
      viewportFrame = 0;
      for (const code of longBlocks) paintBlock(code, true);
    });
  }
  document.addEventListener("scroll", updateViewport, { capture: true, passive: true });
  window.addEventListener("resize", updateViewport);
  document.addEventListener("load", updateViewport, true);

  // When undo/redo replaces the source, WebKit can size the wrapper before
  // including the horizontal scrollbar. Recompute its intrinsic height once
  // without writing styles to the document or pinning heights during edits.
  function fitNewBlocks(codes) {
    const short = [];
    for (const code of codes) {
      if (painted.has(code) || code.classList.contains("language-mermaid")) continue;
      const block = code.closest('[data-type="code-block"]');
      if (block && code.offsetHeight > block.offsetHeight && code.scrollWidth > code.clientWidth) short.push(block);
    }
    if (!short.length) return;
    const sizing = short.map(block => block.animate({ height: ["max-content", "max-content"] }, { fill: "both" }));
    void short[0].offsetHeight; // Flush all corrected boxes together before the next paint.
    sizing.forEach(effect => effect.cancel());
  }

  function refresh(changes) {
    const root = ir()?.element;
    if (!root || !window.hljs) return;
    const dirty = new Set();
    // Vditor splits text around a temporary caret marker when it records
    // undo. Those splits are also live-range edits, not a new code block.
    const textOnly = changes.some(change => change.type === "characterData") &&
      changes.every(change => change.type === "characterData" || (change.type === "childList" &&
        [...change.addedNodes, ...change.removedNodes].every(node =>
          node.nodeType === Node.TEXT_NODE || node.classList?.contains("vditor-wbr"))));
    for (const change of changes) {
      const element = change.target.nodeType === Node.TEXT_NODE ? change.target.parentElement : change.target;
      if (element?.matches(source)) dirty.add(element);
      for (const added of change.addedNodes) {
        if (added.nodeType !== Node.ELEMENT_NODE) continue;
        if (added.matches(source)) dirty.add(added);
        for (const code of added.querySelectorAll(source)) dirty.add(code);
      }
    }
    if (changes.some(change => change.removedNodes.length)) {
      for (const code of painted.keys()) if (!root.contains(code)) clearBlock(code);
    }
    fitNewBlocks(dirty);
    for (const code of dirty) if (root.contains(code)) updateBlock(code, textOnly);
    // An edit higher on the page can expose different lines without a scroll.
    for (const code of longBlocks) {
      if (!dirty.has(code)) { updateViewport(); break; }
    }
  }

  const observer = new MutationObserver(refresh);

  function paintAll() {
    const root = ir()?.element;
    if (root && window.hljs && colors.size) root.querySelectorAll(source).forEach(code => paintBlock(code));
  }

  // Vditor loads the bundled highlighter lazily on the first code block.
  document.addEventListener("load", (event) => {
    // The loader assigns script IDs after this capture listener fires.
    if (event.target instanceof HTMLScriptElement && event.target.src.includes("/highlight.js/")) paintAll();
  }, true);

  function reset() {
    observer.disconnect();
    for (const code of pending.keys()) cancelPaint(code);
    resetNavigation();
    painted.clear();
    longBlocks.clear();
    if (!window.CSS?.highlights) return;
    for (const group of new Set(Object.values(CODE_GROUPS))) {
      const color = new Highlight();
      CSS.highlights.set("perlustra-code-" + group, color);
      colors.set(group, color);
    }
    const root = ir()?.element;
    if (!root) return;
    observer.observe(root, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ["class"] });
    paintAll();
  }

  function selectedCode() {
    const selection = window.getSelection();
    const code = selection.focusNode?.parentElement?.closest(source);
    return code && code.contains(selection.anchorNode) ? code : null;
  }

  // Vditor treats trailing whitespace as outside the block and resets the selection
  // direction on keyup. Keep native movement within code, including blank lines.
  let navigating = null, column = null;
  function resetNavigation() {
    navigating = null;
    column = null;
  }
  document.addEventListener("pointerdown", resetNavigation, true);
  document.addEventListener("beforeinput", resetNavigation, true);
  document.addEventListener("wheel", resetNavigation, { capture: true, passive: true });

  document.addEventListener("keydown", (event) => {
    const vertical = event.key === "ArrowUp" || event.key === "ArrowDown";
    if (!vertical || event.shiftKey || event.metaKey || event.altKey || event.ctrlKey) resetNavigation();
    navigating = null;
    if (event.target !== ir()?.element || composing() || event.isComposing || !event.key.startsWith("Arrow") ||
        event.altKey || event.ctrlKey || event.metaKey) return;
    navigating = selectedCode();
    if (!navigating) return;
    const selection = window.getSelection();
    // WebKit remembers screen x. Crossing a short line can reset horizontal scroll,
    // so keep the exact position for a return to the original long line.
    if (vertical && !event.shiftKey && !column && selection.isCollapsed && navigating.scrollLeft) {
      column = { range: selection.getRangeAt(0).cloneRange(), left: navigating.scrollLeft };
    }
    if (event.key !== "ArrowRight" && event.key !== "ArrowDown") return;
    const tail = document.createRange();
    tail.selectNodeContents(navigating);
    tail.setStart(selection.focusNode, selection.focusOffset);
    // The final newline is Vditor's sentinel, not an extra editable line.
    const text = tail.toString().replace(/\n$/, "");
    if (event.key === "ArrowDown" ? text.includes("\n") : text.length) event.stopPropagation();
  }, true);

  document.addEventListener("keyup", (event) => {
    const code = navigating;
    navigating = null;
    if (!code || !event.key.startsWith("Arrow") || code !== selectedCode()) return resetNavigation();
    event.stopPropagation();
    if (!column || !code.contains(column.range.startContainer) || column.left === code.scrollLeft) return;
    const selection = window.getSelection();
    const origin = column.range.getClientRects()[0], current = selection.getRangeAt(0).getClientRects()[0];
    if (selection.isCollapsed && origin && current && Math.abs(origin.top - current.top) < 1) {
      code.scrollLeft = column.left;
      selection.collapse(column.range.startContainer, column.range.startOffset);
      column = null;
    }
  }, true);

  return { reset };
};
