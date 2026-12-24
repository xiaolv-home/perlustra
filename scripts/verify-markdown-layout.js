// Exercise the same WebKit styles at several widths, even on a laptop display.
(() => {
  const writer = window.perlustraWriter;
  const live = document.querySelector(".vditor-ir pre.vditor-reset");
  const original = live ? writer.value() : document.querySelector("article.proof").textContent;
  const source = live ? document.querySelector("#vditor") : document.querySelector("article.proof");
  const frame = document.createElement("iframe");
  frame.style.cssText = "position:absolute;left:-20000px;top:0;border:0;width:900px;height:800px";
  frame.srcdoc = "<!doctype html><html><head>" +
    [...document.querySelectorAll("link[rel=stylesheet]")].map(link => link.outerHTML).join("") +
    "</head><body>" + source.outerHTML + "</body></html>";

  const check = (ok, description) => { if (!ok) throw new Error(description); };
  const paint = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));

  async function verify() {
    await new Promise(resolve => { frame.onload = resolve; document.body.appendChild(frame); });
    const results = [];
    for (const width of [600, 1000, 1450, 2200, 3400, 1000]) {
      frame.style.width = width + "px";
      await paint();
      const win = frame.contentWindow, doc = frame.contentDocument;
      const root = live ? doc.querySelector(".vditor-ir pre.vditor-reset") : doc.querySelector("article.proof");
      const style = win.getComputedStyle(root);
      const code = root.querySelector(live ? "pre.vditor-ir__marker--pre > code" : "pre code");
      const table = root.querySelector("table");
      const codeBox = live ? code : code.parentElement;
      const contentWidth = root.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
      const bodySize = parseFloat(style.fontSize);
      const codeSize = parseFloat(win.getComputedStyle(code).fontSize);
      const tableSize = parseFloat(win.getComputedStyle(table).fontSize);
      check(win.innerWidth === width, "viewport " + width);
      check(contentWidth > 450 && contentWidth <= 1801, "reading width " + contentWidth);
      check(root.scrollWidth <= root.clientWidth + 1, "document horizontal overflow " + width);
      check(codeBox.scrollWidth > codeBox.clientWidth, "long code remains independently scrollable " + width);
      check(codeBox.clientWidth <= contentWidth + 2, "code is contained " + width);
      results.push({ contentWidth, bodySize, codeSize, tableSize });
    }
    const [narrow, normal, medium, wide, ultrawide, restored] = results;
    check(narrow.contentWidth >= 500 && narrow.contentWidth < normal.contentWidth, "narrow window");
    check(normal.contentWidth >= 800 && normal.contentWidth <= 880, "usual reading column");
    check(medium.contentWidth > normal.contentWidth && wide.contentWidth >= 1550 && wide.contentWidth <= 1670, "wide screen");
    check(ultrawide.contentWidth >= 1740 && ultrawide.contentWidth <= 1801, "ultrawide cap");
    check(normal.bodySize === 17 && wide.bodySize > normal.bodySize && ultrawide.bodySize <= 20, "body type scale");
    check(wide.codeSize > normal.codeSize && wide.tableSize > normal.tableSize, "code and table type scale");
    check(JSON.stringify(normal) === JSON.stringify(restored), "width change is reversible");
    check((live ? writer.value() : source.textContent) === original, "layout changed document contents");
    return "responsive layout checks passed (" + (live ? "writer" : "reader") + ")";
  }
  verify().then(result => { window.responsiveLayoutResult = result; },
    error => { window.responsiveLayoutResult = String(error); }).finally(() => frame.remove());
  return true;
})()
