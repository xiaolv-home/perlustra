// Table structure is edited in Vditor's instant-render DOM. Lute serializes it as Markdown.
"use strict";

window.installWriterTableTools = function ({ area, parseMarkdown, recordUndo, didEdit, copyTable }) {

  const tools = document.querySelector(".writer-table-tools");
  const resizeButton = tools.querySelector("[data-resize-table]");
  const alignButtons = tools.querySelectorAll("[data-table-align]");
  const actionsButton = tools.querySelector("[data-table-actions]");
  const actions = document.getElementById("writer-table-actions");
  const dialog = document.getElementById("writer-table-dialog");
  const form = dialog.querySelector("form");
  const rowCount = form.elements.rows;
  const columnCount = form.elements.columns;
  const grid = dialog.querySelector(".writer-table-grid");
  const title = document.getElementById("writer-table-title");
  const shrink = document.getElementById("writer-table-shrink");
  const submit = form.querySelector('[type="submit"]');
  const maxRows = Number(rowCount.max), maxColumns = Number(columnCount.max);
  let dimensions = null;
  let activeCell = null;
  let menuCell = null;
  let positionFrame = null;

  for (let row = 1; row <= 10; row++) {
    for (let column = 1; column <= 6; column++) {
      const button = document.createElement("button");
      button.type = "button";
      button.tabIndex = -1;
      button.dataset.rows = row;
      button.dataset.columns = column;
      button.title = `${row} 行 × ${column} 列`;
      grid.append(button);
    }
  }

  function editorRange() {
    const root = area();
    const selection = window.getSelection();
    if (!root || !selection.rangeCount) return null;
    const range = selection.getRangeAt(0);
    return root.contains(range.startContainer) && root.contains(range.endContainer) ? range : null;
  }

  function markdownCell(node) {
    const element = node?.nodeType === Node.ELEMENT_NODE ? node : node?.parentElement;
    const cell = element?.closest("th, td");
    const table = cell?.closest("table");
    return table?.matches('table[data-type="table"]') && area()?.contains(table) ? cell : null;
  }

  function selectedCell() {
    const range = editorRange();
    if (!range) return null;
    const cell = markdownCell(range.startContainer);
    return cell && (range.collapsed || cell === markdownCell(range.endContainer)) ? cell : null;
  }

  function movePanel(panel, x, y) {
    const left = Math.max(4, Math.min(x, window.innerWidth - panel.offsetWidth - 4));
    const top = Math.max(4, Math.min(y, window.innerHeight - panel.offsetHeight - 4));
    panel.style.left = `${left}px`;
    panel.style.top = `${top}px`;
  }

  function positionTools() {
    const table = markdownCell(activeCell)?.closest("table");
    const bounds = table?.rows[0]?.getBoundingClientRect();
    const viewport = area()?.getBoundingClientRect();
    const tableBounds = table?.getBoundingClientRect();
    tools.hidden = !bounds || !viewport || tableBounds.bottom <= viewport.top || bounds.top >= viewport.bottom ||
      bounds.right <= viewport.left || bounds.left >= viewport.right;
    if (!tools.hidden) {
      movePanel(tools, Math.max(bounds.left, viewport.left + 4), Math.max(viewport.top + 4, bounds.top - tools.offsetHeight - 4));
    }
  }

  function showSelection(cell = selectedCell()) {
    activeCell = cell;
    if (cell) {
      const table = cell.closest("table");
      const label = `${table.rows.length} × ${table.rows[0].cells.length}`;
      if (resizeButton.textContent !== label) resizeButton.textContent = label;
      resizeButton.setAttribute("aria-label", `调整表格大小，当前 ${label}`);
      const align = table.rows[0].cells[cell.cellIndex].getAttribute("align");
      for (const button of alignButtons) button.setAttribute("aria-pressed", String(button.dataset.tableAlign === align));
    }
    positionTools();
  }

  function placeRange(range) {
    const root = area();
    if (!root) return;
    root.focus({ preventScroll: true });
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  }

  function focusCell(element) {
    const range = document.createRange();
    range.selectNodeContents(element);
    range.collapse(true);
    placeRange(range);
    element.scrollIntoView({ block: "nearest", inline: "nearest" });
  }

  function finishEdit() {
    recordUndo();
    didEdit();
    showSelection();
  }

  function insertTable(rows, columns, at) {
    const root = area();
    if (!root) return;
    const line = (cell) => "|" + ` ${cell} |`.repeat(columns);
    const markdown = [line(" "), line("---"), ...Array(rows - 1).fill(line(" "))].join("\n");
    const table = parseTable(markdown);
    if (!table) return;

    if (at && root.contains(at.startContainer)) placeRange(at);
    recordUndo();

    // Tables are Markdown blocks. Insert beside the current block without replacing selected text
    // or putting a table inside a paragraph, code fence, or another table.
    let block = at?.startContainer;
    while (block?.parentNode && block.parentNode !== root && block !== root) block = block.parentNode;
    if (block === root) root.insertBefore(table, root.childNodes[at.startOffset] ?? null);
    else if (block?.parentNode === root) block.after(table);
    else root.append(table);

    focusCell(table.rows[0].cells[0]);
    finishEdit();
  }

  function parseTable(markdown) {
    const template = document.createElement("template");
    template.innerHTML = parseMarkdown(markdown);
    return template.content.firstElementChild?.matches('table[data-type="table"]')
      ? template.content.firstElementChild : null;
  }

  function removesCells(rows, columns) {
    return dimensions?.cell && (rows < dimensions.rows || columns < dimensions.columns);
  }

  function highlightGrid(rows = rowCount.valueAsNumber, columns = columnCount.valueAsNumber) {
    for (const button of grid.children) {
      button.classList.toggle("selected", Number(button.dataset.rows) <= rows && Number(button.dataset.columns) <= columns);
    }
  }

  function updateSize() {
    highlightGrid();
    shrink.hidden = !removesCells(rowCount.valueAsNumber, columnCount.valueAsNumber);
  }

  function openDimensions(cell = null) {
    if (!area() || dialog.open) return;
    closeActions();
    const table = cell?.closest("table");
    const rows = table?.rows.length ?? 3;
    const columns = table?.rows[0].cells.length ?? 3;
    dimensions = { cell, range: editorRange()?.cloneRange() ?? null, rows, columns };
    rowCount.max = Math.max(maxRows, rows);
    columnCount.max = Math.max(maxColumns, columns);
    rowCount.value = rows;
    columnCount.value = columns;
    title.textContent = cell ? "调整表格大小" : "插入表格";
    submit.textContent = cell ? "应用" : "插入";
    updateSize();
    dialog.showModal();
    rowCount.focus();
    rowCount.select();
  }

  function closeDimensions() {
    const target = dimensions;
    dimensions = null;
    dialog.close();
    if (target?.range && area()?.contains(target.range.startContainer)) placeRange(target.range);
    return target;
  }

  function closeActions() {
    actions.hidden = true;
    actionsButton.setAttribute("aria-expanded", "false");
    menuCell = null;
  }

  function makeCell(tag, alignment = null) {
    const cell = document.createElement(tag);
    if (alignment) cell.setAttribute("align", alignment);
    cell.textContent = " ";
    return cell;
  }

  function convertRow(row, tag) {
    for (const old of Array.from(row.cells)) {
      const cell = makeCell(tag, old.getAttribute("align"));
      cell.replaceChildren(...old.childNodes);
      old.replaceWith(cell);
    }
  }

  function bodyOf(table) {
    return table.tBodies[0] ?? table.createTBody();
  }

  function removeTable(table) {
    const paragraph = document.createElement("p");
    paragraph.setAttribute("data-block", "0");
    paragraph.textContent = "\n";
    table.replaceWith(paragraph);
    return paragraph;
  }

  function insertRow(table, row, column, before) {
    const header = table.tHead.rows[0];
    const isNewHeader = before && row === header;
    const next = document.createElement("tr");
    for (const cell of header.cells) {
      next.append(makeCell(isNewHeader ? "th" : "td", cell.getAttribute("align")));
    }
    if (isNewHeader) {
      header.replaceWith(next);
      convertRow(header, "td");
      bodyOf(table).prepend(header);
    } else if (row === header) {
      bodyOf(table).prepend(next);
    } else {
      if (before) row.before(next);
      else row.after(next);
    }
    return next.cells[column];
  }

  function deleteRow(table, row, column) {
    if (table.rows.length === 1) return removeTable(table);
    const index = row.rowIndex;
    if (index === 0) {
      const header = table.rows[1];
      convertRow(header, "th");
      row.replaceWith(header);
      return header.cells[column];
    }
    row.remove();
    return table.rows[Math.min(index, table.rows.length - 1)].cells[column];
  }

  function insertColumn(table, row, column, before) {
    for (const current of table.rows) {
      const anchor = current.cells[column];
      const next = makeCell(anchor.tagName.toLowerCase());
      if (before) anchor.before(next);
      else anchor.after(next);
    }
    return row.cells[column + (before ? 0 : 1)];
  }

  function deleteColumn(table, row, column) {
    if (row.cells.length === 1) return removeTable(table);
    for (const current of table.rows) current.cells[column].remove();
    return row.cells[Math.min(column, row.cells.length - 1)];
  }

  function resizeTable(cell, rows, columns) {
    if (markdownCell(cell) !== cell) return;
    const table = cell.closest("table");
    const originalColumns = table.rows[0].cells.length;
    if (rows === table.rows.length && columns === originalColumns) return;
    const rowIndex = cell.parentElement.rowIndex;
    const columnIndex = cell.cellIndex;
    editCell(cell, () => {
      while (table.rows.length > rows) table.deleteRow(-1);
      for (const row of table.rows) {
        while (row.cells.length > columns) row.deleteCell(-1);
        while (row.cells.length < columns) row.append(makeCell(row.rowIndex === 0 ? "th" : "td"));
      }
      while (table.rows.length < rows) insertRow(table, table.rows[table.rows.length - 1], 0, false);
      return table.rows[Math.min(rowIndex, rows - 1)].cells[Math.min(columnIndex, columns - 1)];
    });
  }

  function alignColumn(cell, alignment) {
    if (markdownCell(cell) !== cell) return;
    const table = cell.closest("table");
    const column = cell.cellIndex;
    const defaultAlignment = table.rows[0].cells[column].getAttribute("align") === alignment;
    editCell(cell, () => {
      for (const row of table.rows) {
        if (defaultAlignment) row.cells[column].removeAttribute("align");
        else row.cells[column].setAttribute("align", alignment);
      }
      return cell;
    });
  }

  function convertTypedHeader() {
    const range = editorRange();
    if (!range?.collapsed) return false;
    const paragraph = range.startContainer.parentElement;
    if (range.startContainer.nodeType !== Node.TEXT_NODE || !paragraph?.matches('p[data-block="0"]') ||
        paragraph.childElementCount || range.startOffset !== range.startContainer.length) return false;
    const header = paragraph.textContent.trim();
    if (!header.startsWith("|") || !header.endsWith("|")) return false;
    const columns = (header.match(/\\.|\|/g) ?? []).filter(mark => mark === "|").length - 1;
    if (columns < 1 || columns > maxColumns) return false;
    const table = parseTable(`${header}\n|${" --- |".repeat(columns)}\n|${"   |".repeat(columns)}`);
    if (!table?.rows[1]) return false;
    recordUndo();
    paragraph.replaceWith(table);
    focusCell(table.rows[1].cells[0]);
    finishEdit();
    return true;
  }

  function stepCell(backward) {
    const cell = selectedCell();
    if (!cell) return false;
    const { cellIndex: column, parentElement: row } = cell;
    const table = cell.closest("table");
    const width = row.cells.length;
    const index = row.rowIndex * width + column + (backward ? -1 : 1);
    if (index < 0) return false;
    if (index === table.rows.length * width) return editCell(cell, () => insertRow(table, row, 0, false));
    focusCell(table.rows[Math.floor(index / width)].cells[index % width]);
    showSelection();
    return true;
  }

  const edits = {
    "row-before": (table, row, column) => insertRow(table, row, column, true),
    "row-after": (table, row, column) => insertRow(table, row, column, false),
    "row-delete": deleteRow,
    "column-before": (table, row, column) => insertColumn(table, row, column, true),
    "column-after": (table, row, column) => insertColumn(table, row, column, false),
    "column-delete": deleteColumn,
    "table-delete": removeTable
  };

  function editCell(cell, operation) {
    // Preserve the edited cell as the undo destination, even when a menu takes focus.
    if (selectedCell() !== cell) focusCell(cell);
    recordUndo();
    focusCell(operation());
    finishEdit();
    return true;
  }

  function edit(action, cell = selectedCell()) {
    const operation = edits[action];
    if (!cell || !operation || markdownCell(cell) !== cell) return false;
    return editCell(cell, () => operation(cell.closest("table"), cell.parentElement, cell.cellIndex));
  }

  function openActions(cell, x, y) {
    if (!cell || markdownCell(cell) !== cell) return;
    menuCell = cell;
    actions.hidden = false;
    actionsButton.setAttribute("aria-expanded", "true");
    movePanel(actions, x, y);
    actions.querySelector("button").focus({ preventScroll: true });
  }

  tools.addEventListener("pointerdown", event => { event.preventDefault(); });
  resizeButton.addEventListener("click", () => openDimensions(activeCell));
  for (const button of alignButtons) {
    button.addEventListener("click", () => { closeActions(); alignColumn(activeCell, button.dataset.tableAlign); });
  }
  actionsButton.addEventListener("click", () => {
    if (!actions.hidden) { closeActions(); return; }
    const rect = actionsButton.getBoundingClientRect();
    openActions(activeCell, rect.left, rect.bottom + 3);
  });
  document.addEventListener("contextmenu", event => {
    const cell = markdownCell(event.target);
    if (!cell) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    if (selectedCell() !== cell) focusCell(cell);
    showSelection(cell);
    openActions(cell, event.clientX, event.clientY);
  }, true);
  actions.addEventListener("click", event => {
    const command = event.target.closest("button");
    if (!command) return;
    const target = menuCell;
    closeActions();
    if (command.hasAttribute("data-table-copy") && target && markdownCell(target) === target) {
      focusCell(target);
      void copyTable(target.closest("table"));
    } else {
      edit(command.dataset.tableEdit, target);
    }
  });
  actions.addEventListener("keydown", event => {
    if (event.key === "Escape") {
      event.preventDefault();
      const target = menuCell;
      closeActions();
      if (markdownCell(target) === target && target) focusCell(target);
    }
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      const buttons = Array.from(actions.querySelectorAll("button"));
      const step = event.key === "ArrowDown" ? 1 : -1;
      const index = buttons.indexOf(document.activeElement);
      buttons[(index + step + buttons.length) % buttons.length].focus({ preventScroll: true });
    }
  });
  document.addEventListener("pointerdown", event => {
    if (tools.contains(event.target) || actions.contains(event.target) || dialog.open) return;
    closeActions();
    showSelection(markdownCell(event.target));
  });
  document.addEventListener("selectionchange", () => {
    if (actions.hidden && !dialog.open && !tools.contains(document.activeElement)) showSelection();
  });

  function trackViewport() {
    if (positionFrame !== null || (!activeCell && actions.hidden)) return;
    positionFrame = requestAnimationFrame(() => {
      positionFrame = null;
      if (!actions.hidden) closeActions();
      positionTools();
    });
  }
  window.addEventListener("resize", trackViewport);
  window.addEventListener("scroll", trackViewport, { capture: true, passive: true });

  grid.addEventListener("pointerover", event => {
    const button = event.target.closest("button");
    if (button) highlightGrid(Number(button.dataset.rows), Number(button.dataset.columns));
  });
  grid.addEventListener("pointerleave", () => highlightGrid());
  grid.addEventListener("click", event => {
    const button = event.target.closest("button");
    if (!button) return;
    rowCount.value = button.dataset.rows;
    columnCount.value = button.dataset.columns;
    updateSize();
    if (!removesCells(rowCount.valueAsNumber, columnCount.valueAsNumber)) form.requestSubmit();
  });
  form.addEventListener("input", updateSize);
  form.addEventListener("submit", event => {
    event.preventDefault();
    const rows = rowCount.valueAsNumber, columns = columnCount.valueAsNumber;
    if (!dimensions || !form.reportValidity() || !Number.isInteger(rows) || !Number.isInteger(columns)) return;
    const target = closeDimensions();
    if (target.cell) resizeTable(target.cell, rows, columns);
    else insertTable(rows, columns, target.range);
  });
  dialog.addEventListener("cancel", event => { event.preventDefault(); closeDimensions(); });
  dialog.querySelector("[data-cancel-table]").addEventListener("click", closeDimensions);

  return {
    openInsert: () => openDimensions(),
    addRow: () => edit("row-after"),
    deleteRow: () => edit("row-delete"),
    stepCell,
    convertTypedHeader,
    reset() {
      if (dialog.open) dialog.close();
      closeActions();
      dimensions = null;
      showSelection(null);
    }
  };
};
