// Perlustra's Markdown writer: Vditor in instant-render mode (Typora-style: the text is laid out as
// you type, the Markdown marks show only where the caret is), with Typora's shortcuts, images
// pasted into ./assets, and a small bridge to the app. Everything is local; nothing loads from
// the network.
(function () {
  "use strict";
  const BASE = "perlustra://app/vditor";
  const bridge = window.webkit.messageHandlers.writer;
  let editor = null;
  let mode = "ir";
  let changeTimer = null;

  const post = (m) => bridge.postMessage(m);
  const dark = () => window.matchMedia("(prefers-color-scheme: dark)").matches;

  let lastSent = null;
  let pendingChange = false;
  let revision = 0;
  function scheduleChange() {
    cancelReadingRestore();
    refreshMarks();
    if (!pendingChange) {
      pendingChange = true;
      post({ type: "pending", revision: ++revision });
    }
    clearTimeout(changeTimer);
    changeTimer = setTimeout(() => {
      const v = markdownValue();
      if (pendingChange || v !== lastSent) post({ type: "change", markdown: v, revision });
      pendingChange = false;
      lastSent = v;
    }, 120);
  }

  function snapshot() {
    if (!editor) throw new Error("Editor unavailable");
    const text = markdownValue();
    clearTimeout(changeTimer);
    lastSent = text;
    pendingChange = false;
    return { text, revision };
  }

  function applyTheme() {
    if (!editor) return;
    const d = dark();
    const was = vd().options.theme;
    editor.setTheme(d ? "dark" : "classic", d ? "dark" : "light", d ? "github-dark" : "github",
                    BASE + "/dist/css/content-theme");
    // Diagrams are drawn in the theme's colours, so a switch has to draw them again.
    vd().options.theme = d ? "dark" : "classic";
    if (was !== vd().options.theme && area() && area().querySelector(".language-mermaid")) editor.setValue(markdownValue(), false);
  }
  window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", applyTheme);

  // Pasted or dropped pictures are saved by the app next to the document (./assets/…), then
  // linked with a relative path, the way Typora does by default.
  async function upload(files) {
    for (const file of files) {
      if (!file.type.startsWith("image/")) continue;
      const data = await new Promise((resolve) => {
        const r = new FileReader();
        r.onload = () => resolve(String(r.result).split(",")[1] || "");
        r.readAsDataURL(file);
      });
      const markdown = await bridge.postMessage({ type: "image", name: file.name || "image.png", data });
      if (markdown) editor.insertValue(markdown);
    }
    scheduleChange();
    return null;
  }

  function create(markdown, m, outline) {
    cancelReadingRestore();
    pendingEdit = false;
    isComposing = false;
    clearCompositionKey();
    if (editor) editor.destroy();
    mode = m;
    editor = new Vditor("vditor", {
      value: markdown,
      mode: m,
      theme: dark() ? "dark" : "classic",
      cdn: BASE,
      lang: "zh_CN",
      icon: "ant",
      height: "100%",
      cache: { enable: false },
      placeholder: "开始写作…",
      // The toolbar stays hidden (Typora has none); its buttons carry the commands and shortcuts.
      toolbar: ["headings", "bold", "italic", "strike", "link", "list", "ordered-list", "check", "outdent", "indent",
                "quote", "line", "code", "inline-code", "table", "outline", "undo", "redo"],
      toolbarConfig: { hide: true, pin: false },
      outline: { enable: !!outline, position: "left" },
      counter: { enable: false },
      tab: "    ",
      preview: {
        mode: "editor",
        delay: 300,
        hljs: { style: dark() ? "github-dark" : "github", lineNumber: false },
        math: { engine: "KaTeX", inlineDigit: true },
        markdown: { toc: true, mark: true, footnotes: true, autoSpace: false, sanitize: true, codeBlockPreview: true, mathBlockPreview: true },
        theme: { current: dark() ? "dark" : "light", path: BASE + "/dist/css/content-theme" }
      },
      upload: { accept: "image/*", handler: upload },
      link: { isOpen: false, click: (el) => post({ type: "link", href: el.getAttribute("href") || el.textContent }) },
      input: () => {
        pendingEdit = false;
        scheduleChange();
      },
      after: () => {
        tableTools.reset();
        applyTheme();
        caretToStart();
        // Vditor defers the first undo snapshot for 800 ms. A quick first
        // composition can cancel it and make the committed word the baseline.
        if (mode === "ir" && !vd().undo.ir.undoStack.length) {
          clearTimeout(vd().ir.processTimeoutId);
          vd().undo.addToUndoStack(vd());
        }
        refreshMarks();
        codeTools.reset();
        post({ type: "ready", mode });
      }
    });
  }

  /// Opens at the top with the caret at the beginning (focusing alone would jump to the end).
  function caretToStart() {
    const el = area();
    if (!el) return;
    el.focus({ preventScroll: true });
    const r = document.createRange();
    r.setStart(el, 0);
    r.collapse(true);
    const sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(r);
    el.scrollTop = 0;
    window.scrollTo(0, 0);
  }

  // MARK: Commands (Typora's menu and shortcuts)

  const vd = () => editor && editor.vditor;
  const area = () => vd() && vd()[mode] && vd()[mode].element;

  const CODE_SOURCE = '[data-type="code-block"] > pre.vditor-ir__marker--pre > code';

  // Vditor normally records a change after an idle delay, inserting a
  // temporary marker at the *current* selection. Finish a pending edit
  // before a click can move its marker to a different line or block.
  let pendingEdit = false;
  document.addEventListener("input", event => {
    if (event.target !== area() || mode !== "ir") return;
    pendingEdit = true;
  }, true);
  function finishPendingEdit() {
    if (!pendingEdit || isComposing || mode !== "ir" || !area()) return;
    pendingEdit = false;
    clearTimeout(vd().ir.processTimeoutId);
    recordUndo();
  }
  window.addEventListener("pointerdown", finishPendingEdit, true);
  const cancelReadingRestore = window.installWriterViewport(area, CODE_SOURCE);

  function recordUndo() {
    const state = vd(), history = state.undo;
    // Vditor records the caret as a wbr. A move between cells is not an edit.
    const content = html => html.replaceAll("<wbr>", "")
      .replaceAll('class="vditor-ir__node vditor-ir__node--expand"', 'class="vditor-ir__node"');
    const previous = content(history[state.currentMode].lastText);
    const current = content(history.addCaret(state, true));
    if (current !== previous) history.addToUndoStack(state);
  }

  const tableTools = window.installWriterTableTools({
    area: () => mode === "ir" ? area() : null,
    parseMarkdown: (markdown) => vd().lute.Md2VditorIRDOM(markdown),
    recordUndo,
    didEdit: scheduleChange,
    copyTable: (table) => copyWriterTable(table)
  });

  function markdownValue() {
    if (!editor) return "";
    const root = area();
    const inCellCode = "td code, th code";
    if (mode !== "ir" || !root ||
        !Array.from(root.querySelectorAll(inCellCode)).some((code) => code.textContent.includes("|"))) return editor.getValue();
    // Lute escapes pipes in regular cells but misses pipes in inline code.
    // Protect them in a detached copy so the saved table keeps its columns on reopen.
    let marker = "\uE000";
    const html = root.innerHTML;
    while (html.includes(marker)) marker += "_";
    const copy = root.cloneNode(true);
    for (const code of copy.querySelectorAll(inCellCode)) {
      const walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT);
      while (walker.nextNode()) walker.currentNode.data = walker.currentNode.data.replaceAll("|", marker);
    }
    return vd().lute.VditorIRDOM2Md(copy.innerHTML).replace(/\u00a0/g, " ").replaceAll(marker, "\\|");
  }

  function click(name) {
    const el = vd() && vd().toolbar.elements[name];
    if (el) el.children[0].dispatchEvent(new CustomEvent("click"));
    scheduleChange();
  }

  function heading(level) {
    const target = area();
    if (!target) return;
    const e = new KeyboardEvent("keydown", { metaKey: true, altKey: true, code: "Digit" + level, key: String(level), bubbles: true, cancelable: true });
    e.perlustraSynthetic = true;
    target.dispatchEvent(e);
    scheduleChange();
  }

  function paragraph() {
    const btn = vd() && vd().toolbar.elements.headings && vd().toolbar.elements.headings.children[0];
    if (btn && btn.classList.contains("vditor-menu--current")) btn.dispatchEvent(new CustomEvent("click"));
  }

  function wrap(before, after) {
    const sel = editor.getSelection();
    editor.updateValue(before + sel + after);
  }

  // Undo and redo replace the editing surface, including the horizontal scroller.
  function historyCommand(name) {
    finishPendingEdit();
    const left = caretElement()?.closest(CODE_SOURCE)?.scrollLeft;
    click(name);
    const code = caretElement()?.closest(CODE_SOURCE);
    const selection = window.getSelection();
    if (!code || !selection.isCollapsed || code.scrollWidth <= code.clientWidth) return;
    if (left) code.scrollLeft = left;
    const rect = caretRect(selection.getRangeAt(0));
    if (rect) revealColumn(code, rect);
  }

  function revealColumn(code, rect) {
    const box = code.getBoundingClientRect();
    if (rect.left < box.left) code.scrollLeft += rect.left - box.left - 16;
    if (rect.right > box.right) code.scrollLeft += rect.right - box.right + 16;
  }

  const commands = {
    h1: () => heading(1), h2: () => heading(2), h3: () => heading(3), h4: () => heading(4), h5: () => heading(5), h6: () => heading(6),
    paragraph,
    bold: () => click("bold"), italic: () => click("italic"), strike: () => click("strike"),
    underline: () => wrap("<u>", "</u>"), highlight: () => wrap("==", "=="),
    inlineCode: () => click("inline-code"), link: () => click("link"),
    image: () => post({ type: "pickImage" }),
    codeBlock: () => click("code"), mathBlock: () => editor.insertValue("\n$$\n\n$$\n"),
    quote: () => click("quote"), orderedList: () => click("ordered-list"), bulletList: () => click("list"),
    taskList: () => click("check"), table: () => tableTools.openInsert(), rule: () => click("line"),
    indent: () => click("indent"), outdent: () => click("outdent"),
    outline: () => click("outline"), undo: () => historyCommand("undo"), redo: () => historyCommand("redo"),
    selectLine: () => selectBy("lineboundary"), selectWord: () => selectBy("word"),
    clearFormat, moveUp: () => moveBlock(-1), moveDown: () => moveBlock(1), addTableRow: tableTools.addRow
  };

  function selectBy(unit) {
    const sel = window.getSelection();
    sel.modify("move", "backward", unit);
    sel.modify("extend", "forward", unit);
  }

  /// Takes off whatever the caret or selection is inside of (⌘\\).
  function clearFormat() {
    for (const name of ["bold", "italic", "strike", "inline-code"]) {
      const el = vd() && vd().toolbar.elements[name];
      if (el && el.children[0].classList.contains("vditor-menu--current")) click(name);
    }
  }

  /// The caret's element, if the caret is in the document.
  function caretElement() {
    const sel = window.getSelection(), root = area();
    if (!sel.rangeCount || !root || !root.contains(sel.anchorNode)) return null;
    return sel.anchorNode.nodeType === 1 ? sel.anchorNode : sel.anchorNode.parentElement;
  }

  /// The paragraph, list item or table row the caret is in moves past its neighbour. The
  /// neighbour is what actually moves in the page, so the caret stays where it is.
  function moveBlock(direction) {
    const el = caretElement(), root = area();
    if (!el) return;
    let block = el.closest("tbody tr") || el.closest("li");
    if (!block) {
      block = el;
      while (block.parentElement && block.parentElement !== root) block = block.parentElement;
      if (block === root || block.parentElement !== root) return;
    }
    const other = direction < 0 ? block.previousElementSibling : block.nextElementSibling;
    if (!other) return;
    block.parentElement.insertBefore(other, direction < 0 ? block.nextSibling : block);
    vd().undo.addToUndoStack(vd());
    scheduleChange();
  }

  // MARK: Reading the page as it changes: focus, typewriter, outline, underlines, selection count

  const modes = { focus: false, typewriter: false };
  const modeStyle = document.head.appendChild(document.createElement("style"));
  const highlights = window.CSS && CSS.highlights;

  /// Styled from a rule rather than a class on the paragraph, so nothing can end up in the file.
  function refreshModes() {
    const root = area();
    let rule = modes.typewriter ? ".vditor-ir pre.vditor-reset { padding-bottom: 60vh !important; }" : "";
    if (modes.focus && root) {
      let block = caretElement();
      while (block && block.parentElement !== root) block = block.parentElement;
      if (block) {
        const n = Array.prototype.indexOf.call(root.children, block) + 1;
        rule += `.vditor-ir pre.vditor-reset > * { transition: opacity .15s; }
                 .vditor-ir pre.vditor-reset > :not(:nth-child(${n})) { opacity: .26; }`;
      }
    }
    if (modeStyle.textContent !== rule) modeStyle.textContent = rule;
  }

  // WebKit positions the end of a text node containing a newline on
  // the preceding line. Undo recording can also insert empty text nodes.
  // Find the next nonempty node at the same logical line start.
  function codeLineStart(range) {
    const node = range.startContainer, offset = range.startOffset;
    if (!range.collapsed || node.nodeType !== Node.TEXT_NODE ||
        !node.parentElement?.matches(CODE_SOURCE) || node.parentElement.childElementCount ||
        node.parentElement.classList.contains("language-mermaid")) return null;
    let previous = node, before = offset;
    while (before === 0 && previous.previousSibling?.nodeType === Node.TEXT_NODE) {
      previous = previous.previousSibling;
      before = previous.length;
    }
    if (!before || previous.data[before - 1] !== "\n") return null;
    let next = node, after = offset;
    while (after === next.length && next.nextSibling?.nodeType === Node.TEXT_NODE) {
      next = next.nextSibling;
      after = 0;
    }
    if (after < next.length) return [next, after];
    // The last newline is a sentinel, not an extra editable line.
    return [previous, before - 1];
  }

  // Native input and IME need the real selection on that line, too.
  // Only collapsed selections in plain code are eligible. Avoid rewriting
  // selections during composition, drag selection or ordinary caret motion.
  let attemptedCaret = null;
  document.addEventListener("selectionchange", () => {
    const sel = window.getSelection();
    if (mode !== "ir" || isComposing || !sel.isCollapsed || !sel.rangeCount || !area()?.contains(sel.focusNode)) {
      attemptedCaret = null;
      return;
    }
    const range = sel.getRangeAt(0), point = codeLineStart(range);
    if (!point || (point[0] === range.startContainer && point[1] === range.startOffset)) {
      attemptedCaret = null;
      return;
    }
    if (attemptedCaret?.node === range.startContainer && attemptedCaret.offset === range.startOffset &&
        attemptedCaret.target === point[0] && attemptedCaret.targetOffset === point[1]) return;
    attemptedCaret = { node: range.startContainer, offset: range.startOffset, target: point[0], targetOffset: point[1] };
    sel.collapse(...point);
  });

  function caretRect(range) {
    const point = codeLineStart(range);
    if (point) {
      const [node, offset] = point;
      if (offset < node.length) {
        const line = range.cloneRange();
        line.setStart(node, offset);
        line.setEnd(node, offset + (node.data.codePointAt(offset) > 0xFFFF ? 2 : 1));
        const rect = line.getClientRects()[0];
        if (rect) return new DOMRect(rect.left, rect.top, 0, rect.height);
      }
    }
    return range.getClientRects()[0];
  }

  function centreCaret() {
    const sel = window.getSelection(), root = area();
    if (!modes.typewriter || !root || !sel.rangeCount || !root.contains(sel.anchorNode)) return;
    const r = sel.getRangeAt(0).cloneRange();
    r.collapse(false);
    const rect = caretRect(r) || (caretElement() && caretElement().getBoundingClientRect());
    if (!rect) return;
    cancelReadingRestore();
    const box = root.getBoundingClientRect();
    root.scrollTop += rect.top - (box.top + box.height * 0.42);
  }

  /// The section being read shows in the outline.
  function refreshOutline() {
    const root = area(), outline = vd() && vd().outline && vd().outline.element;
    if (!root || !outline || !outline.offsetWidth) return;
    const line = root.getBoundingClientRect().top + 80;
    let current = null;
    for (const h of root.querySelectorAll(":scope > h1, :scope > h2, :scope > h3, :scope > h4, :scope > h5, :scope > h6")) {
      if (h.getBoundingClientRect().top > line) break;
      current = h;
    }
    for (const span of outline.querySelectorAll("li > span")) {
      span.classList.toggle("perlustra-outline-current", !!current && span.getAttribute("data-target-id") === current.id);
    }
  }

  /// Inline <u> stays as text between two tags in the writer; this draws the line it asks for.
  function refreshUnderlines() {
    const root = area();
    if (!highlights || !root) return;
    const ranges = [];
    for (const open of root.querySelectorAll('[data-type="html-inline"]')) {
      if (open.textContent !== "<u>") continue;
      for (let n = open.nextSibling; n; n = n.nextSibling) {
        if (n.nodeType === 1 && n.getAttribute("data-type") === "html-inline" && n.textContent === "</u>") {
          const r = document.createRange();
          r.setStartAfter(open);
          r.setEndBefore(n);
          ranges.push(r);
          break;
        }
      }
    }
    highlights.set("perlustra-underline", new Highlight(...ranges));
  }

  // Places to fill in, written 〔like this〕; MarkdownTemplate.blanks finds them the same way.
  const blankPattern = /〔[^〔〕\n]{1,60}〕/g;

  /// The places still to fill in on the page, as ranges in document order.
  function blankRanges() {
    const root = area();
    if (!root || !root.textContent.includes("〔")) return [];
    const ranges = [];
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      if (!node.nodeValue.includes("〔") || node.parentElement.closest(".vditor-ir__preview")) continue;
      for (const match of node.nodeValue.matchAll(blankPattern)) {
        if (/^〔\d+〕$/.test(match[0])) continue;
        const r = document.createRange();
        r.setStart(node, match.index);
        r.setEnd(node, match.index + match[0].length);
        ranges.push(r);
      }
    }
    return ranges;
  }

  function refreshBlanks() {
    if (highlights) highlights.set("perlustra-blank", new Highlight(...blankRanges()));
  }

  /// Selects the next or previous place to fill in, so typing replaces it. False if none are left.
  function stepToBlank(backwards) {
    const ranges = blankRanges();
    if (!ranges.length) return false;
    const sel = window.getSelection();
    const root = area();
    const here = sel.rangeCount && root.contains(sel.anchorNode) ? sel.getRangeAt(0) : null;
    // Range comparison: START_TO_END is this range's end against the other's start, END_TO_START
    // this range's start against the other's end.
    const isAfter = (r) => r.compareBoundaryPoints(Range.END_TO_START, here) >= 0;
    const isBefore = (r) => r.compareBoundaryPoints(Range.START_TO_END, here) <= 0;
    let target;
    if (!here) target = backwards ? ranges[ranges.length - 1] : ranges[0];
    else if (backwards) target = ranges.filter(isBefore).pop() || ranges[ranges.length - 1];
    else target = ranges.find(isAfter) || ranges[0];
    root.focus();
    sel.removeAllRanges();
    sel.addRange(target);
    const box = target.getBoundingClientRect(), view = root.getBoundingClientRect();
    if (box.top < view.top + 40 || box.bottom > view.bottom - 40) root.scrollTop += box.top - (view.top + view.height * 0.38);
    return true;
  }

  let marksFrame = 0, marksTimer = 0, contentChanged = false;
  function refreshMarks(changed = true) {
    contentChanged ||= changed;
    const refresh = () => {
      refreshModes();
      refreshOutline();
      if (contentChanged) {
        contentChanged = false;
        refreshUnderlines();
        refreshBlanks();
      }
    };
    cancelAnimationFrame(marksFrame);
    clearTimeout(marksTimer);
    // A covered window gets no animation frames, and its marks should still be right when it shows.
    if (document.hidden) marksTimer = setTimeout(refresh, 16);
    else marksFrame = requestAnimationFrame(refresh);
  }

  let selectedChars = 0, selectionTimer = null;
  document.addEventListener("selectionchange", () => {
    if (!editor) return;
    // Moving the caret doesn't change template blanks or HTML underlines.
    if (modes.focus) refreshMarks(false);
    clearTimeout(selectionTimer);
    if (!selectedChars && window.getSelection().isCollapsed) return;
    selectionTimer = setTimeout(() => {
      const root = area(), sel = window.getSelection();
      const inside = root && sel.rangeCount && root.contains(sel.anchorNode);
      const n = inside ? Array.from(sel.toString().replace(/\s/g, "")).length : 0;
      if (n !== selectedChars) { selectedChars = n; post({ type: "selection", chars: n }); }
    }, 120);
  });

  // WebKit normally moves the caret itself. Repair a plain click only when the
  // previously selected range is still live, leaving drags and extended selections alone.
  let selectionBeforeClick = null;
  const plainPrimary = (e) => e.button === 0 && !e.shiftKey && !e.metaKey && !e.ctrlKey && !e.altKey;
  window.addEventListener("pointerdown", (e) => {
    selectionBeforeClick = null;
    const root = area(), selection = window.getSelection();
    if (!plainPrimary(e) || isComposing || !inEditor(e) ||
        !selection.rangeCount || selection.isCollapsed || !root.contains(selection.anchorNode)) return;
    selectionBeforeClick = { root, range: selection.getRangeAt(0).cloneRange(), x: e.clientX, y: e.clientY };
  }, true);
  window.addEventListener("click", (e) => {
    const before = selectionBeforeClick;
    selectionBeforeClick = null;
    if (!before || !plainPrimary(e) || e.detail !== 1 || area() !== before.root ||
        !inEditor(e) || Math.hypot(e.clientX - before.x, e.clientY - before.y) > 4) return;
    const selection = window.getSelection();
    if (!selection.rangeCount || selection.isCollapsed || !before.root.contains(before.range.commonAncestorContainer)) return;
    const range = selection.getRangeAt(0);
    if (range.compareBoundaryPoints(Range.START_TO_START, before.range) ||
        range.compareBoundaryPoints(Range.END_TO_END, before.range)) return;
    const caret = document.caretRangeFromPoint(e.clientX, e.clientY);
    if (caret && before.root.contains(caret.startContainer)) {
      selection.collapse(caret.startContainer, caret.startOffset);
    } else {
      selection.collapseToEnd();
    }
  });

  document.addEventListener("scroll", () => { if (editor) refreshOutline(); }, true);
  document.addEventListener("keyup", (e) => {
    if (e.key.startsWith("Arrow") || e.key === "Enter" || e.key === "Backspace") centreCaret();
  }, true);
  document.addEventListener("input", centreCaret, true);

  // MARK: Code blocks

  const writing = {
    source: CODE_SOURCE,
    ir: () => mode === "ir" ? vd()?.ir : null,
    composing: () => isComposing
  };
  const codeTools = window.installWriterCode(writing);
  window.installWriterInput(writing);
  window.installWriterCaret({ ...writing, caretRect });

  const handleFenceKey = window.installWriterFence({
    ...writing,
    prepareUndo: event => vd().undo.recordFirstPosition(vd(), event),
    reveal(code, range) {
      const rect = caretRect(range);
      if (!rect) return;
      revealColumn(code, rect);
      if (modes.typewriter) return;
      const root = area(), view = root.getBoundingClientRect();
      if (rect.bottom > view.bottom - 8) root.scrollTop += Math.ceil(rect.bottom - view.bottom + 8);
      else if (rect.top < view.top) root.scrollTop -= Math.ceil(view.top - rect.top);
    }
  });

  /// ⌘↩ in a code block: a new paragraph below it, since the block's last line has nowhere else to go.
  function leaveCodeBlock() {
    const el = caretElement();
    const block = el && el.closest('[data-type="code-block"]');
    if (!block) return false;
    const p = document.createElement("p");
    p.setAttribute("data-block", "0");
    p.appendChild(document.createTextNode("\n"));
    block.after(p);
    const r = document.createRange();
    r.setStart(p.firstChild, 0);
    r.collapse(true);
    const sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(r);
    vd().undo.addToUndoStack(vd());
    return true;
  }

  // MARK: Find and replace

  const search = { query: "", ranges: [], index: -1 };

  // Search and replace share the same text nodes. Markdown syntax, link targets
  // and rendered duplicates of a code block must never be replacement targets.
  function* searchableText() {
    const root = area();
    if (!root) return;
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const node = walker.currentNode, p = node.parentElement;
      if (p.closest('.vditor-ir__preview, [data-type$="-marker"]')) continue;
      const marker = p.closest(".vditor-ir__marker");
      if (!marker || marker.closest(".vditor-ir__marker--pre")) yield node;
    }
  }

  // Native editing and undo markers can split one visible string into
  // several adjacent text nodes. Search the entire run without crossing
  // Markdown elements such as links, inline formatting or table cells.
  function* searchableRuns() {
    let nodes = [];
    for (const node of searchableText()) {
      if (nodes.length && nodes.at(-1).nextSibling !== node) {
        yield nodes;
        nodes = [];
      }
      nodes.push(node);
    }
    if (nodes.length) yield nodes;
  }

  function literalPattern(query) {
    // Match the original string. Lowercasing can shift UTF-16 offsets (e.g. İ).
    return new RegExp(query.replace(/[.*+?^\${}()|[\]\\]/g, "\\$&"), "giu");
  }

  function matches(query) {
    const found = [];
    if (!query) return found;
    const pattern = literalPattern(query);
    for (const nodes of searchableRuns()) {
      const text = nodes.map(node => node.data).join("");
      let index = 0, start = 0;
      for (const hit of text.matchAll(pattern)) {
        while (index < nodes.length - 1 && start + nodes[index].length <= hit.index) {
          start += nodes[index++].length;
        }
        const r = document.createRange();
        r.setStart(nodes[index], hit.index - start);
        const end = hit.index + hit[0].length;
        while (index < nodes.length - 1 && start + nodes[index].length < end) {
          start += nodes[index++].length;
        }
        r.setEnd(nodes[index], end - start);
        found.push(r);
      }
    }
    return found;
  }

  function paintSearch() {
    if (!highlights) return;
    const current = search.ranges[search.index];
    const others = new Highlight();
    for (const range of search.ranges) if (range !== current) others.add(range);
    highlights.set("perlustra-find", others);
    const currentMark = current ? new Highlight(current) : new Highlight();
    currentMark.priority = 2;
    highlights.set("perlustra-find-current", currentMark);
  }

  function showCurrentMatch(select) {
    const r = search.ranges[search.index], root = area();
    paintSearch();
    if (!r) return;
    cancelReadingRestore();
    if (select) {
      const sel = window.getSelection();
      sel.removeAllRanges();
      sel.addRange(r);
    }
    requestAnimationFrame(() => {
      if (r !== search.ranges[search.index] || root !== area() || !root.contains(r.startContainer)) return;
      const rect = r.getClientRects()[0] || r.startContainer.parentElement.getBoundingClientRect();
      const code = r.startContainer.parentElement.closest(CODE_SOURCE);
      if (code) revealColumn(code, rect);
      const box = root.getBoundingClientRect();
      if (rect.top < box.top + 40 || rect.bottom > box.bottom - 40) root.scrollTop += rect.top - box.top - box.height / 3;
    });
  }

  /// step: 1 or -1 moves through the matches; 0 is a new or changed query. Returns [number, total].
  function find(query, step) {
    const changed = query !== search.query;
    search.query = query;
    search.ranges = matches(query);
    const count = search.ranges.length;
    if (!count) {
      search.index = -1;
    } else if (changed || search.index < 0) {
      // Start from what is on screen, not back at the top of the document.
      const top = area().getBoundingClientRect().top;
      search.index = Math.max(0, search.ranges.findIndex((r) => {
        const rect = r.getClientRects()[0];
        return rect && rect.top >= top;
      }));
      if (step < 0) search.index = (search.index - 1 + count) % count;
    } else {
      search.index = (search.index + step + count) % count;
    }
    showCurrentMatch(true);
    return [search.index + 1, count];
  }

  function replaceCurrent(query, replacement) {
    finishPendingEdit();
    if (query !== search.query) search.index = -1;
    search.query = query;
    search.ranges = matches(query);
    if (!search.ranges.length) { search.index = -1; paintSearch(); return [0, 0]; }
    const at = Math.max(0, Math.min(search.index, search.ranges.length - 1));
    const sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(search.ranges[at]);
    area().focus({ preventScroll: true });
    document.execCommand("insertText", false, replacement);
    finishPendingEdit();
    scheduleChange();
    search.ranges = matches(query);
    const count = search.ranges.length;
    // A replacement that contains the query must not be found again.
    const skip = Array.from(replacement.matchAll(literalPattern(query))).length;
    search.index = count ? (at + skip) % count : -1;
    showCurrentMatch(true);
    return [search.index + 1, count];
  }

  function replaceAll(query, replacement) {
    if (!query || !editor) return 0;
    const pattern = literalPattern(query);
    finishPendingEdit();
    // Saving the caret for undo may split nodes. Search runs after the
    // snapshot and only join the nodes that are actually replaced.
    recordUndo();
    let count = 0;
    const edits = [];
    for (const nodes of searchableRuns()) {
      const original = nodes.map(node => node.data).join("");
      const text = original.replace(pattern, () => { count += 1; return replacement; });
      if (text !== original) edits.push([nodes, text]);
    }
    if (edits.length) {
      for (const [nodes, text] of edits) {
        nodes[0].data = text;
        for (const node of nodes.slice(1)) node.remove();
      }
      // Refresh code previews and record the batch in Vditor as a single edit.
      editor.setValue(markdownValue(), false);
      // Vditor defers its own history update. Immediate Cmd-Z must undo this batch.
      recordUndo();
      scheduleChange();
    }
    search.query = query;
    search.ranges = matches(query);
    search.index = search.ranges.length ? 0 : -1;
    paintSearch();
    return count;
  }

  function endSearch() {
    search.query = "";
    search.ranges = [];
    search.index = -1;
    if (highlights) { highlights.delete("perlustra-find"); highlights.delete("perlustra-find-current"); }
  }

  const PAIRS = { "*": ["*", "*"], "_": ["_", "_"], "`": ["`", "`"], "~": ["~~", "~~"], '"': ['"', '"'], "'": ["'", "'"],
                  "(": ["(", ")"], "[": ["[", "]"], "{": ["{", "}"] };

  /// Some text on one line is selected, outside code.
  function wrapsSelection() {
    const sel = window.getSelection(), el = caretElement();
    return !!el && !sel.isCollapsed && !sel.toString().includes("\n") && !el.closest('[data-type="code-block"], code');
  }

  let isComposing = false, compositionEnded = false, confirmingWithReturn = false;
  const inEditor = (e) => e.target instanceof Node && area()?.contains(e.target);

  function clearCompositionKey() {
    compositionEnded = false;
    confirmingWithReturn = false;
  }

  window.addEventListener("compositionstart", (e) => {
    if (!inEditor(e)) return;
    clearCompositionKey();
    isComposing = true;
  }, true);
  window.addEventListener("compositionend", (e) => {
    if (!inEditor(e)) return;
    isComposing = false;
    // WebKit dispatches the IME's keydown (keyCode 229) after committing
    // marked text. A normal Return, including the first key after switching
    // input sources, has its own keydown and must still insert a newline.
    compositionEnded = true;
  }, true);
  window.addEventListener("keyup", clearCompositionKey, true);
  window.addEventListener("pointerdown", clearCompositionKey, true);
  window.addEventListener("blur", (e) => {
    if (e.target !== window && e.target !== area()) return;
    isComposing = false;
    clearCompositionKey();
  }, true);
  window.addEventListener("beforeinput", (e) => {
    // Keep native candidate insertion while rejecting a newline from the same press.
    if (confirmingWithReturn && inEditor(e) && (e.inputType === "insertParagraph" || e.inputType === "insertLineBreak")) {
      e.preventDefault();
    }
  }, true);

  // Typora's shortcuts, caught before Vditor sees the keystroke. Vditor's own shortcuts that
  // clash with the app (⌘O open, ⌘J AI, ⌘L rotate…) are passed on to the app's menus.
  window.addEventListener("keydown", (e) => {
    if (e.perlustraSynthetic || !editor || !inEditor(e)) return;
    const cmd = e.metaKey, alt = e.altKey, shift = e.shiftKey, ctrl = e.ctrlKey, code = e.code;
    const isReturn = e.key === "Enter" || code === "Enter" || code === "NumpadEnter";
    const imeKey = e.isComposing || (e.keyCode === 229 && (!isReturn || isComposing || compositionEnded));
    if (!imeKey && isComposing) {
      // Switching input sources can interrupt composition without an end event.
      // A regular key is no longer part of that composition.
      isComposing = false;
      const state = vd()?.[mode];
      if (state) state.composingLock = false;
    }
    clearCompositionKey();
    if (imeKey) {
      // Vditor inserts newlines itself in code blocks and lists, so keep the IME's
      // Return out of its handler without cancelling the system's candidate commit.
      if (isReturn) {
        confirmingWithReturn = true;
        e.stopImmediatePropagation();
      }
      return;
    }
    const run = (name) => { e.preventDefault(); e.stopImmediatePropagation(); commands[name](); };
    // Use the editor's history for both macOS undo and redo after structural table edits.
    if (cmd && !alt && !ctrl && (code === "KeyZ" || e.key.toLowerCase() === "z")) return run(shift ? "redo" : "undo");
    if (cmd && !alt && !ctrl && !shift) {
      const digit = /^Digit([0-6])$/.exec(code);
      if (digit) return run(digit[1] === "0" ? "paragraph" : "h" + digit[1]);
      if (code === "KeyU") return run("underline");
      if (code === "KeyL") return run("selectLine");
      if (code === "KeyD") return run("selectWord");
      if (code === "Backslash") return run("clearFormat");
      if (isReturn && (tableTools.addRow() || leaveCodeBlock())) { e.preventDefault(); e.stopImmediatePropagation(); return; }
      if (code === "BracketRight") return run("indent");
      if (code === "BracketLeft") return run("outdent");
      if (code === "Slash") { e.preventDefault(); e.stopImmediatePropagation(); post({ type: "toggleSource" }); return; }
    }
    if (ctrl && !cmd && !alt && code === "Backquote") return run(shift ? "strike" : "inlineCode");
    if (cmd && ctrl && !alt && !shift && code === "ArrowUp") return run("moveUp");
    if (cmd && ctrl && !alt && !shift && code === "ArrowDown") return run("moveDown");
    if (!cmd && !ctrl && !alt && (code === "F8" || code === "F9")) {
      e.preventDefault();
      post({ type: "toggleMode", name: code === "F8" ? "focus" : "typewriter" });
      return;
    }
    if (cmd && shift && !alt && !ctrl && (e.key === "Backspace" || code === "Backspace") && tableTools.deleteRow()) {
      e.preventDefault();
      e.stopImmediatePropagation();
      return;
    }
    if (handleFenceKey(e)) return;
    if (code === "Tab" && !cmd && !ctrl && !alt && (tableTools.stepCell(shift) || stepToBlank(shift))) {
      e.preventDefault();
      e.stopImmediatePropagation();
      return;
    }
    if (isReturn && !cmd && !ctrl && !alt) {
      if (!shift && tableTools.convertTypedHeader()) {
        e.preventDefault();
        e.stopImmediatePropagation();
        return;
      }
    }
    // Typing a mark over selected text puts it around the text (Typora's auto-pairing).
    const pair = PAIRS[e.key];
    if (pair && !cmd && !ctrl && !alt && wrapsSelection()) {
      e.preventDefault();
      e.stopImmediatePropagation();
      wrap(pair[0], pair[1]);
      scheduleChange();
      return;
    }
    if (cmd && ctrl && !alt && !shift && code === "KeyI") return run("image");
    if (cmd && ctrl && !alt && !shift && code === "Digit1") return run("outline");
    if (cmd && shift && !alt && !ctrl && code === "KeyH") return run("highlight");
    if (cmd && alt && !ctrl && !shift) {
      const map = { KeyC: "codeBlock", KeyB: "mathBlock", KeyQ: "quote", KeyO: "orderedList", KeyU: "bulletList",
                    KeyX: "taskList", KeyT: "table", Minus: "rule" };
      if (map[code]) return run(map[code]);
    }
    const vditorOnly = cmd && !alt && !ctrl && (
      (!shift && ["KeyO", "KeyL", "KeyJ", "KeyE", "KeyH", "KeyD", "KeyG", "KeyM", "KeyP", "Quote", "Semicolon"].includes(code)) ||
      (shift && ["KeyI", "KeyO", "KeyB", "KeyE", "KeyJ", "KeyF", "KeyG", "KeyL", "KeyC", "KeyR"].includes(code)));
    if (vditorOnly) e.stopImmediatePropagation();
  }, true);

  // Not every change goes through Vditor's input callback (toolbar actions, IME, cut, drops):
  // mark pending edits immediately, but avoid serializing the document on navigation keys.
  for (const type of ["input", "cut", "drop", "compositionend"]) {
    document.addEventListener(type, () => { if (editor) scheduleChange(); }, true);
  }

  // A web address pasted over selected text makes that text a link.
  window.addEventListener("paste", (e) => {
    if (!editor) return;
    const url = (e.clipboardData && e.clipboardData.getData("text/plain") || "").trim();
    if (!/^(https?:\/\/|mailto:)\S+$/.test(url) || !wrapsSelection()) return;
    if (/<table[\s>]/i.test(e.clipboardData.getData("text/html"))) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    wrap("[", `](${url})`);
    scheduleChange();
  }, true);

  // Vditor's copy button copies from a hidden box, which is empty by the time it is clicked, so
  // nothing reached the clipboard. Hand the code block's text to the app instead.
  document.addEventListener("click", (e) => {
    const button = e.target.closest(".vditor-copy span");
    if (!button) return;
    e.stopPropagation();
    const pre = button.closest("pre"), node = pre.closest(".vditor-ir__node");
    const code = (node && node.querySelector("pre.vditor-ir__marker--pre > code")) || pre.querySelector("code");
    post({ type: "copy", text: code.textContent.replace(/\u00a0/g, " ").replace(/\n$/, "") });
    button.setAttribute("aria-label", "已复制");
  }, true);

  const copyWriterTable = window.installMarkdownTableCopy(area, (table) => {
    const copy = table.cloneNode(true);
    // Converting a whole table through Markdown can split a code span containing a pipe.
    // Export each cell's formatted contents while keeping the existing table geometry.
    for (const row of copy.rows) {
      for (const cell of row.cells) {
        if (cell.childElementCount) {
          cell.innerHTML = vd().lute.VditorIRDOM2HTML('<p data-block="0">' + cell.innerHTML + "</p>").trim();
        }
      }
    }
    return copy.outerHTML;
  }, false);

  // MARK: The app's side

  window.perlustraWriter = {
    load(markdown, m, outline) { create(markdown, m || "ir", outline); return true; },
    value: markdownValue,
    snapshot,
    setValue(markdown) { if (editor) { editor.setValue(markdown, false); scheduleChange(); } return true; },
    setMode(m, outline) { const v = this.value(); create(v, m, outline); return true; },
    command(name) { if (commands[name]) { commands[name](); scheduleChange(); return true; } return false; },
    focus() { if (editor) editor.focus(); return true; },
    insert(markdown) { if (editor) { editor.insertValue(markdown); scheduleChange(); } return true; },
    setModes(focus, typewriter) {
      modes.focus = focus;
      modes.typewriter = typewriter;
      refreshModes();
      centreCaret();
      return true;
    },
    find, replaceCurrent, replaceAll, endSearch
  };
  post({ type: "loaded" });
})();
