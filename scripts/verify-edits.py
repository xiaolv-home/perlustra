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
