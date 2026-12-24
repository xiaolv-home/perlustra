// Keep ordinary typing on WebKit's native path. Structural edits belong to Vditor.
"use strict";

window.installWriterInput = function ({ source, ir, composing }) {
  // A single, plain top-level paragraph with no Markdown syntax. Never intercept
  // creation or removal of a paragraph, markup, whitespace or a change of structure.
  const plainText = /^[\p{L}\p{N} ，。！？、；：]+$/u;
  function plainParagraph(p, target, event) {
    if (p.tagName !== "P" || p.parentElement !== ir().element) return false;
    const text = p.textContent;
    if (!text || !plainText.test(text)) return false;
    if (event.inputType === "insertText") return !!event.data && plainText.test(event.data) && !event.data.includes(" ");
    return target.endOffset - target.startOffset === 1 && text.length > 1 && target.startContainer.data[target.startOffset] !== " ";
  }

  function selectedCode() {
    const selection = window.getSelection();
    const node = selection.focusNode;
    const code = node?.nodeType === Node.TEXT_NODE ? node.parentElement : node;
    if (code?.tagName !== "CODE" || !code.matches(source) || code.childElementCount || code.classList.contains("language-mermaid") ||
        !code.contains(selection.anchorNode) || !ir()?.element.contains(code)) return null;
    return code;
  }

  // WebKit can replace the sentinel when typing on the final empty line.
  // Both the native character path and composition commit must retain it.
  function restoreSentinel(code) {
    if (!code.textContent.endsWith("\n")) code.appendChild(document.createTextNode("\n"));
  }

  // WebKit finishes marked text inside the visible source. Vditor normally
  // rebuilds the block on compositionend, losing its scrollbar for one frame.
  // Keep native edits in the same plain code node, just like ordinary typing.
  let markedCode = null;
  document.addEventListener("compositionstart", (event) => {
    markedCode = event.target === ir()?.element ? selectedCode() : null;
  }, true);
  document.addEventListener("compositionend", (event) => {
    const code = markedCode;
    markedCode = null;
    const state = ir();
    if (!code || event.target !== state?.element || code !== selectedCode()) return;
    // On an empty line WebKit may consume the trailing newline used by
    // Vditor as a sentinel. Restore it after marked text is committed so
    // Return, Backspace and the Markdown serializer see the same boundary.
    restoreSentinel(code);
    // Release Vditor's composition lock in place of its reparse. Document
    // listeners still receive the event for the caret and dirty state.
    state.composingLock = false;
    event.stopPropagation();
  }, true);

  // Use Vditor's one-shot input path for native single-node edits. It still records
  // history and reports changes, but leaves WebKit's selection and scroll container intact.
  let editing = null;
  const nativeEdits = new Set(["insertText", "deleteContentBackward", "deleteContentForward"]);
  document.addEventListener("beforeinput", (event) => {
    editing = null;
    if (event.target !== ir()?.element || composing() || event.isComposing || !nativeEdits.has(event.inputType)) return;
    const [target] = event.getTargetRanges?.() || [];
    if (!target || target.startContainer.nodeType !== Node.TEXT_NODE || target.startContainer !== target.endContainer) return;
    const element = target.startContainer.parentElement;
    if (!element || element.childElementCount) return;
    if ((element.matches(source) && !element.classList.contains("language-mermaid")) ||
        plainParagraph(element, target, event)) editing = element;
  }, true);

  document.addEventListener("input", (event) => {
    const element = editing;
    editing = null;
    // WebKit sends the committed input before compositionend. Schedule undo
    // on this input alone, never for intermediate pinyin or its removal.
    if (event.inputType === "insertFromComposition" && markedCode &&
        event.target === ir()?.element && markedCode === selectedCode()) {
      ir().preventInput = true;
      return;
    }
    if (!element || !element.isConnected || composing() || event.isComposing || !nativeEdits.has(event.inputType) ||
        event.target !== ir()?.element || !element.contains(window.getSelection().focusNode) || element.childElementCount) return;
    if (element.matches(source)) restoreSentinel(element);
    ir().preventInput = true;
  }, true);
};
