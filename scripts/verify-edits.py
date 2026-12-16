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

    excel = folder / "save.xlsx"
    shutil.copyfile(ROOT / "fixtures/office/sales.xlsx", excel)
    output = run(excel, "sheet:edit:2,1=48123", "sheet:select:1,1,14,3", "sheet:save")
    require(output, "已选 42 格")
    require(output, "SHEET saved true")
    output = run(excel, "sheet:cell:2,1", "sheet:col:5")
    require(output, "SHEET cell B3 = 48123")
    require(output, "addr F1")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="perlustra-roundtrip-") as directory:
        verify(Path(directory))
    print("Markdown 与 Excel 编辑、保存及回读通过")
