"""Exercise the debug app's editors on private copies and check files after reopening."""

from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "build/app.noindex/Perlustra.app/Contents/MacOS/Perlustra"


def run(document: Path, *commands: str) -> str:
    args = [str(APP), "--snapshot", str(document.parent / "screens"), "--delay", "0.5"]
    for command in commands:
        args.extend(["--cmd", command])
    return subprocess.run(
        [*args, str(document)], check=True, text=True, stdout=subprocess.PIPE, timeout=50
    ).stdout


def require(output: str, expected: str) -> None:
    if expected not in output:
        raise RuntimeError(f"调试程序未返回 {expected!r}\n{output[-1200:]}")


def verify(folder: Path) -> None:
    markdown = folder / "sample.md"
    shutil.copyfile(ROOT / "fixtures/docs/README.md", markdown)
    output = run(
        markdown,
        r"do:set:# 回读验证\n\n表格测试\n\n|列一|列二|\n|---|---|\n|苹果|42|\n",
        "do:mode:2",
        "do:mode:1",
        "do:save",
        "dump",
    )
    require(output, "MD saved true")
    require(output, "DUMP mode=1 dirty=false")
    require(markdown.read_text(encoding="utf-8-sig"), "回读验证")
    reopened = run(markdown, "do:js:document.querySelector('table')?.innerText")
    require(reopened, "苹果")
    require(reopened, "42")

    fences = folder / "笔记 副本.md"
    fences.write_text("# Day 8\n\n```python\nprint(100)\n```\n", encoding="utf-8")
    output = run(
        fences,
        r"do:set:# Day 8\n\n```python\nprint(100)\n```\n\n# Day 9\n\n```python\n\n```\n",
        "do:save",
        "do:js:window.perlustraWriter.replaceAll('Day 9', 'Day 10')",
        "do:save",
        "dump",
    )
    if output.count("MD saved true") != 2:
        raise RuntimeError(f"空代码块连续保存失败\n{output[-1200:]}")
    require(output, "DUMP mode=1 dirty=false")
    require(fences.read_text(encoding="utf-8"), "print(100)\n```\n\n# Day 10\n\n```python\n\n```")
    reopened = run(fences, r"do:js:window.perlustraWriter.value().includes('# Day 10\n\n```python\n\n```') ? 'fence ok' : 'missing'")
    require(reopened, "fence ok")

    article = folder / "writer.md"
    article.write_text(
        "**sales** 与 *斜体*，乘法 1 * 2 İ。\n\n"
        "| 字段 | 内容 |\n| --- | --- |\n| sales | 示例 |\n\n"
        "[sales](https://example.invalid/sales)\n\n"
        "~~~python\nprint('sales')\n~~~\n",
        encoding="utf-8",
    )
    checks = (ROOT / "scripts/verify-writer.js").read_text(encoding="utf-8")
    output = run(article, "do:js:" + checks, "do:save", "dump")
    require(output, "writer checks passed")
    require(output, "MD saved true")
    text = article.read_text(encoding="utf-8-sig")
    require(text, "**GMV** 与 *斜体*，乘法 1 × 2 İ。")
    require(text, "[GMV](https://example.invalid/sales)")
    require(text, "print('GMV')")
    reopened = run(article, "do:js:Array.from(document.querySelector('table').rows,r=>r.cells.length).join(',')")
    require(reopened, "3,3,3")

    combos = folder / "writer-combos.md"
    combos.write_text(
        '销售数据报告\n\n- 第一项\n- 第二项\n\n| 名称 | 值 |\n| --- | --- |\n| 甲 | 乙 |\n\n'
        '~~~python\nmessage = "' + "x" * 250 + 'NEEDLE"\n~~~\n\n[报告](https://example.invalid/报告)\n',
        encoding="utf-8",
    )
    combo_checks = (ROOT / "scripts/verify-writer-combos.js").read_text(encoding="utf-8")
    output = run(combos, "do:js:" + combo_checks, "do:js:window.combosResult", "do:save")
    require(output, "writer combo checks passed")
    require(output, "MD saved true")
    require(combos.read_text(encoding="utf-8-sig"), "[总结](https://example.invalid/报告)")

    source_format = folder / "source-format.md"
    source_format.write_text("旧正文\n", encoding="utf-8")
    output = run(source_format, "do:mode:2", "do:set:新正文", "do:format:h1", "do:save")
    require(output, "MD saved true")
    if source_format.read_text(encoding="utf-8-sig") != "# 新正文\n":
        raise RuntimeError("源码切回正文时格式命令丢失")
    output = run(source_format, "do:mode:2", r"do:set:新内容👽\n\n- 第一项", "do:rapidMode:1,2,1,2,1", "do:save")
    require(output, "MD saved true")
    require(source_format.read_text(encoding="utf-8-sig"), "新内容👽\n\n- 第一项")

    first, second = folder / "source-first.md", folder / "source-second.md"
    first.write_text("第一原文\n", encoding="utf-8")
    second.write_text("第二原文\n", encoding="utf-8")
    output = run(
        first, "do:mode:2", "do:set:第一修改", f"addtab:{second}", "do:mode:2", "do:set:第二修改",
        "nexttab", "do:sourceUndo", "dump", "nexttab", "do:status", "do:save",
    )
    require(output, 'MD sourceUndo → mode=2 dirty=false draft=false text="第一原文')
    require(output, 'MD status → mode=2 dirty=true draft=false text="第二修改')
    require(output, "MD saved true")
    require(first.read_text(encoding="utf-8-sig"), "第一原文")
    require(second.read_text(encoding="utf-8-sig"), "第二修改")

    code = folder / "typing-in-code.md"
    code.write_text(
        "开头\n\n" * 24 + '~~~python\nmessage = "' + "区域" * 100 + '"\n'
        + "print(42)\n" * 40 + "if is_\nprint(21)\nprint(17)\n~~~\n\n" + "后文\n\n" * 12,
        encoding="utf-8",
    )
    typing = (ROOT / "scripts/verify-writer-code.js").read_text(encoding="utf-8")
    output = run(code, "do:js:" + typing, "do:js:window.codePositionResult", "do:save", "dump")
    require(output, "code position checks passed")
    require(output, "MD saved true")
    saved = code.read_text(encoding="utf-8-sig")
    require(saved, "if is_ok:\n")
    require(saved, "    x\nprint(21)\nprint(17)")

    ime = folder / "code-ime.md"
    ime.write_text(
        '~~~python\nmessage = "' + "区域" * 100 + '"\n# 中文\n~~~\n\n# Day 0.2\n\n说明正文\n', encoding="utf-8",
    )
    ime_checks = (ROOT / "scripts/verify-writer-ime.js").read_text(encoding="utf-8")
    output = run(ime, "do:js:" + ime_checks, "do:js:window.imeResult", "do:save")
    require(output, "code IME checks passed")
    require(output, "MD saved true")
    require(ime.read_text(encoding="utf-8-sig"), '# 中文是\n')
    caret_checks = (ROOT / "scripts/verify-writer-caret.js").read_text(encoding="utf-8")
    reopened = run(
        ime, "do:js:perlustraWriter.value()", "do:magnify:1.2",
        "do:js:" + caret_checks, "do:js:window.caretResult",
    )
    require(reopened, "# 中文是")
    require(reopened, "magnified caret checks passed")

    returns = folder / "ime-return.md"
    returns.write_text(
        "# Test\n\n~~~python\nif good:\n    # \n~~~\n\n# Next\n\n说明文字\n\n~~~sql\n\n~~~\n\n尾部正文\n",
        encoding="utf-8",
    )
    return_checks = (ROOT / "scripts/verify-writer-return.js").read_text(encoding="utf-8")
    output = run(returns, "do:js:" + return_checks, "do:save")
    require(output, "writer Return checks passed")
    require(output, "MD saved true")
    require(returns.read_text(encoding="utf-8-sig"), "你\n\n\n~~~")

    line_end = folder / "line-end.md"
    line_end.write_text(
        '# Day 8\n\n~~~python\nfrom example import Client\nimport json\n\n'
        'client = Client(api_key="sample",base_url="http://127.0.0.1:8000/v1")\n~~~\n\n'
        '# More\n\n~~~python\nif ready:\n    print("中文👽")\n~~~\n\n'
        '~~~sql\nSELECT ' + "x" * 220 + ' FROM source\nWHERE (\n~~~\n\n'
        '~~~python\n\n~~~\n\n正文。\n',
        encoding="utf-8",
    )
    line_checks = (ROOT / "scripts/verify-writer-line-end.js").read_text(encoding="utf-8")
    output = run(line_end, "do:js:" + line_checks, "do:js:0", "do:js:window.lineEndResult", "do:save")
    require(output, "line-end checks passed (20)")
    require(output, "MD saved true")
    require(line_end.read_text(encoding="utf-8-sig"), "中文\n()\n~~~")

    entry = folder / "entry.md"
    entry.write_text(
        "前文 **加粗**\n\n~~~\nSELECT city FROM sales WHERE id = 100;\n"
        "SELECT city FROM sales WHERE id = 101;\n~~~\n\n后文\n",
        encoding="utf-8",
    )
    entry_checks = (ROOT / "scripts/verify-writer-entry.js").read_text(encoding="utf-8")
    output = run(entry, "do:js:" + entry_checks, "do:js:window.entryResult", "do:save")
    require(output, "code entry checks passed")
    require(output, "MD saved true")
    saved = entry.read_text(encoding="utf-8-sig")
    for text in ("前文 **加粗**", "id = 10023;", "id = 101;", "后文"):
        require(saved, text)

    fences = folder / "two-fences.md"
    fences.write_text(
        "# Day 0.1\n\n~~~python\nif good:\n~~~\n\n# Day 0.2\n\n说明正文\n\n"
        "~~~sql\nSELECT\n~~~\n\n后面的文字\n\n~~~python\n\n~~~\n", encoding="utf-8",
    )
    fence_checks = (ROOT / "scripts/verify-writer-fence.js").read_text(encoding="utf-8")
    output = run(fences, "do:js:" + fence_checks, "do:js:window.fenceResult", "do:save")
    require(output, "fence checks passed")
    require(output, "MD saved true")
    saved = fences.read_text(encoding="utf-8-sig")
    for text in ("if good:\n    []", "# Day 0.2", "说明正文", "SELECT(\n  \n)", "后面的文字", "print(1)"):
        require(saved, text)

    typing_doc = folder / "typing.md"
    sql = "".join(f"SELECT city FROM sales WHERE id = {i};\n" for i in range(1000, 1200))
    typing_doc.write_text("正文编辑\n\n~~~sql\n" + sql + "~~~\n", encoding="utf-8")
    typing_checks = (ROOT / "scripts/verify-writer-typing.js").read_text(encoding="utf-8")
    output = run(typing_doc, "do:js:" + typing_checks, "do:js:window.typingResult", "do:save", "dump")
    require(output, "writer typing checks passed")
    require(output, "MD saved true")
    typed = typing_doc.read_text(encoding="utf-8-sig")
    require(typed, "正文测试编辑")
    require(typed, sql)

    long_document = folder / "reading-position.md"
    long_document.write_text(
        "# FirstTarget\n\n" + "段落\n\n~~~python\nprint(42)\n~~~\n\n" * 60, encoding="utf-8"
    )
    positions = (ROOT / "scripts/verify-writer-viewport.js").read_text(encoding="utf-8")
    output = run(long_document, "do:js:" + positions, "do:js:window.positionResult", "dump")
    require(output, "position checks passed")
    require(output, "DUMP mode=1 dirty=false")

    responsive = folder / "responsive-layout.md"
    responsive.write_text(
        "# 大屏布局\n\n" + "这是一段用来检查自适应排版的正文。 " * 12 + "\n\n"
        "| 字段 | 值 |\n| --- | --- |\n| 营业额 | 42 |\n\n"
        '~~~python\nvalue = "' + "测试abc" * 160 + '"\nprint(value)\n~~~\n',
        encoding="utf-8",
    )
    layout = (ROOT / "scripts/verify-markdown-layout.js").read_text(encoding="utf-8")
    output = run(
        responsive, "do:js:" + layout, "do:js:window.responsiveLayoutResult",
        "do:mode:0", "do:js:" + layout, "do:js:window.responsiveLayoutResult", "dump",
    )
    require(output, "responsive layout checks passed (writer)")
    require(output, "responsive layout checks passed (reader)")
    require(output, "DUMP mode=0 dirty=false")

    sorted_csv = folder / "sorted-undo.csv"
    sorted_csv.write_text("name,qty\nA,10\nB,20\nC,30\n", encoding="utf-8")
    output = run(
        sorted_csv, "sheet:header:on", "sheet:sort:1,asc", "sheet:select:1,1,1,1", "sheet:type:100",
        "sheet:select:2,1,2,1", "sheet:type:200", "sheet:clear", "sheet:select:2,0,2,0",
        "sheet:insrows:below", "sheet:undo", "sheet:save",
    )
    require(output, "addr B3 | formula 20")
    require(output, "SHEET saved true")
    if sorted_csv.read_text(encoding="utf-8-sig").splitlines() != ["name,qty", "A,100", "B,200", "C,30"]:
        raise RuntimeError("排序后改值、撤销插行或保存 CSV 丢失了编辑")
    print("CSV 排序、编辑、撤销及回读通过")

    excel = folder / "save.xlsx"
    shutil.copyfile(ROOT / "fixtures/office/sales.xlsx", excel)
    output = run(
        excel, "sheet:edit:2,1=48123", "sheet:select:1,1,14,3",
        f"addtab:{article}", "where", "nexttab", "where",
        "sheet:save", "sheet:edit:3,1=57", "sheet:save", "where",
    )
    require(output, "已选 42 格")
    require(output, "file=writer.md unsaved=false sheet=false")
    require(output, "file=save.xlsx unsaved=true sheet=false")
    require(output, "file=save.xlsx unsaved=false sheet=false")
    if output.count("SHEET saved true") != 2:
        raise RuntimeError(output[-1200:])
    output = run(
        excel, "sheet:cell:2,1", "sheet:cell:3,1", "sheet:col:5",
        "sheet:edit:3,1=441", f"addtab:{article}", "nexttab", "closetab", "where",
    )
    require(output, "SHEET cell B3 = 48123")
    require(output, "SHEET cell B4 = 57")
    require(output, "addr F1")
    require(output, "file=save.xlsx unsaved=true sheet=true")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="perlustra-roundtrip-") as directory:
        verify(Path(directory))
    print("Markdown 与 Excel 编辑、保存及回读通过")
