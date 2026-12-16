"use strict";

// The control sits outside the document so a copy never alters the text being edited.
window.installMarkdownTableCopy = function (documentRoot, toHTML = (table) => table.outerHTML, showHoverButton = true) {
  const button = document.createElement("button");
  const label = "拷贝表格";
  button.className = "perlustra-copy-table";
  button.type = "button";
  button.textContent = label;
  button.hidden = true;
  if (!showHoverButton) return copyTable;
  document.body.appendChild(button);

  let table = null, resetLabel = null;
  function position() {
    if (!table || !documentRoot()?.contains(table)) {
      button.hidden = true;
      return;
    }
    const bounds = table.getBoundingClientRect();
    const firstRow = table.rows[0]?.getBoundingClientRect();
    button.hidden = !firstRow || bounds.bottom <= 0 || bounds.top >= window.innerHeight ||
      firstRow.right <= 0 || firstRow.left >= window.innerWidth;
    if (button.hidden) return;
    button.style.left = Math.max(button.offsetWidth + 4, Math.min(firstRow.right, window.innerWidth - 4)) + "px";
    button.style.top = Math.max(4, bounds.top - button.offsetHeight) + "px";
  }

  function targetTable(target) {
    if (!(target instanceof Element) || button.contains(target)) return;
    const nearby = target.closest("table");
    const next = nearby && documentRoot()?.contains(nearby) ? nearby : null;
    if (table === next && !button.hidden) return;
    if (table !== next) {
      clearTimeout(resetLabel);
      button.textContent = label;
      table = next;
    }
    position();
  }

  document.addEventListener("pointerover", (e) => targetTable(e.target), true);
  document.addEventListener("pointerout", (e) => {
    if (!e.relatedTarget) { table = null; button.hidden = true; }
  }, true);
  window.addEventListener("resize", position);
  window.addEventListener("scroll", position, { capture: true, passive: true });
  button.addEventListener("pointerdown", (e) => e.preventDefault());
  button.addEventListener("click", async () => {
    const source = table;
    if (!source || !documentRoot()?.contains(source)) return;
    button.disabled = true;
    const copied = await copyTable(source);
    button.disabled = false;
    if (table !== source) return;
    button.textContent = copied ? "已拷贝" : "拷贝失败";
    clearTimeout(resetLabel);
    resetLabel = setTimeout(() => { button.textContent = label; }, 1600);
  });

  return copyTable;

  async function copyTable(source) {
    if (!source || !documentRoot()?.contains(source)) return false;
    try {
      const clean = cleanTable(toHTML(source));
      if (!clean?.rows.length) return false;
      const text = tableText(clean);
      const html = '<!doctype html><html><head><meta charset="utf-8"></head><body>' + clean.outerHTML + "</body></html>";
      return await window.webkit.messageHandlers.markdownTable.postMessage({ text, html });
    } catch (_) {
      return false;
    }
  }

  function cleanTable(html) {
    const fragment = DOMPurify.sanitize(html, {
      RETURN_DOM_FRAGMENT: true,
      ALLOWED_TAGS: ["table", "caption", "thead", "tbody", "tfoot", "tr", "th", "td", "p",
                     "a", "strong", "b", "em", "i", "s", "del", "u", "mark", "code", "sup", "sub", "br"],
      ALLOWED_ATTR: ["href", "title", "align", "style", "colspan", "rowspan", "scope"],
      ALLOW_DATA_ATTR: false,
      ALLOW_ARIA_ATTR: false
    });
    const clean = fragment.querySelector("table");
    if (!clean) return null;
    for (const link of clean.querySelectorAll("a[href]")) {
      const href = link.getAttribute("href");
      if (href.includes("|")) link.setAttribute("href", href.replaceAll("|", "%7C"));
    }
    // Keep alignment, without exporting the app theme or document-supplied CSS.
    for (const node of clean.querySelectorAll("[style]")) {
      const align = node.style.textAlign;
      node.removeAttribute("style");
      if (node.matches("td,th") && ["left", "right", "center"].includes(align)) node.style.textAlign = align;
    }
    clean.removeAttribute("style");
    return clean;
  }

  function tableText(table) {
    const spanEnds = [];
    const rows = Array.from(table.rows, (row, index) => {
      const fields = [];
      let column = 0;
      for (const cell of row.cells) {
        while (spanEnds[column] > index) fields[column++] = "";
        const text = cellText(cell);
        fields[column] = text.trim() ? text : "";
        const end = column + cell.colSpan;
        const rowEnd = cell.rowSpan || row.parentElement.rows.length - row.sectionRowIndex;
        for (; column < end; column++) {
          if (fields[column] === undefined) fields[column] = "";
          spanEnds[column] = index + rowEnd;
        }
      }
      return fields;
    });
    const width = rows.reduce((n, fields) => Math.max(n, fields.length), 0);
    const quote = (text) => /[\t\r\n"]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text;
    return rows.map((row) => Array.from({ length: width }, (_, i) => quote(row[i] ?? "")).join("\t")).join("\n");
  }

  function cellText(node) {
    if (node.nodeType === Node.TEXT_NODE) return node.data;
    if (node.nodeName === "BR") return "\n";
    return Array.from(node.childNodes, cellText).join("");
  }
};
