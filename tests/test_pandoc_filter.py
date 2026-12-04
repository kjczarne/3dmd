"""
Tests for the Pandoc Lua filter (pandoc-filter/threedmd.lua).

The filter carries its own port of the parser and renderer.  These tests run
it through Pandoc and check that it renders exactly like the Python
implementation.  They are skipped when ``pandoc`` (3.1 or later) is not on PATH.
"""

from __future__ import annotations

import json
import random
import shutil
import subprocess
from pathlib import Path

import pytest

from threedmd.parser import parse
from threedmd.renderer import render

ROOT = Path(__file__).resolve().parent.parent
FILTER = ROOT / "pandoc-filter" / "threedmd.lua"
EXAMPLES = sorted((ROOT / "examples").glob("*.3dmd"))
PANDOC = shutil.which("pandoc")

pytestmark = pytest.mark.skipif(PANDOC is None, reason="pandoc is not installed")

# Runs the filter's renderer on every case in a JSON file.
HARNESS = """
dofile(arg[1])
local f = io.open(arg[2], "rb")
local cases = pandoc.json.decode(f:read("a"), false)
f:close()
local out = {}
for i, case in ipairs(cases) do out[i] = threedmd_render(case.source, case.depth) end
io.write(pandoc.json.encode(out))
"""

CASES = [
    "Untagged.\n\n{depth=2}\nDeep content.",
    "We found three hits{depth=1}, all stable{depth=2}.",
    "```python\nx = {depth=3}\n```\n\n{d2}\nAfter.",
    "Before.\n\n{sd2}\nText.\n\n```python\nx = 1\n```\n\nMore text.\n{e}",
    "{sd2}outer {sd3}inner{e} back to 2{e} untagged",
    "Plain start. {sd2}Carried\n\nacross blocks.{e} Plain end.",
    "A{d1}. {sd2}B{d3} rest.{e}",
    "{sd2}\n\nBlock span content.\n\n{e}\n\nUntagged after.",
    "{d2}\nSummary{d2}, with detail{d3}.",
    "{depth=2}\nBase. {sd3}Detail.{e} End.",
    "{sd2}\nSpan para.\n\n{d3}\nOverride para.\n{e}",
    "{d2}\nA{d3} b {sd4}c{e}.\n\nStray {e} close and empty {sd2}{e} span.",
    "{d2}\nSee this{d3}:\n```\nx = '{d3}'\n```",
    "- one\n- two{d2}\n- three",
    "- parent\n  - child{d3}\n- sibling",
    "> - one\n> - two{d2}",
    "## Methods\nWe did X.{d2}\n## Results\nY.",
    "| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |{d3}",
    "Six years{d1}, starting in Poland\nin 1939{d2}.",
    "Write `x{d2}` or ``{e}`` to tag{d3}.",
    "Euler: $\\mathrm{e}^x$ and $x_{d2}$.",
    "{d2}\n$$\n\\sum_{d1} \\mathrm{e}\n$$",
    "It cost $5 and $10{d2}.",
    "{d2}\n\n\nBlank lines after the tag.",
    "{d2}\nFirst{d3}\n{d4}\nSecond",
]

# Fragments for generated documents: tags, lists, headings, tables, code,
# math and the awkward cases around them.
FRAGMENTS = [
    "Plain text.", "Some text{d2} and more{d3}.", "Ends here{d1}, extra{d3}.",
    "- item", "- item{d2}", "* star item{d3}", "1. first{d1}", "2) second{d2}",
    "12345678901. long{d2}", "  - nested{d3}", "## Heading", "## Deep{d2}",
    "####### seven", "#tag{d2}", "> quote{d2}", "> - quoted item{d3}", ">  # spaced",
    "| a | b |", "|---|---|", "| 1 | 2 |{d3}", "{d2}", "{depth=3}", "  {d1}  ",
    "{sd2}", "{start depth=3}", "{e}", "{end}", "", "", "", "   ",
    "```", "````", "~~~", "code {d2} line", "`code{d2}`", "``a`b{d2}``", "`unclosed{d2}",
    "$x_{d2}$", "$$", "\\mathrm{e}", "$ spaced$", "\\$escaped$", "$a\\$b$", "$5 and $10{d2}",
    "$a$1 then{d2}", "$a {d2}$", "$a\\\\$b{d3}$", "$$x{d2}$$", "$$$a{d2}$", "$a{d2}\\", "\\",
    "\\`not code{d2}`", "a \\`b{d2}` c{d3}`", "``{d2}`", "x```{d3}```",
    "text {sd2}open", "close{e} rest", "{sd3}{e}", "{d2} leading", "mid {depth=4} tag",
    "{start  depth=2}inline", "*emph{d2}*", "x{d0}y", "{d}", "{depth=}", "{ e }",
]


def _generated_documents(count: int, seed: int = 3) -> list[str]:
    rng = random.Random(seed)
    docs = []
    for _ in range(count):
        lines = [rng.choice(FRAGMENTS) for _ in range(rng.randint(1, 14))]
        docs.append("\n".join(lines) + rng.choice(["", "\n"]))
    return docs


def _lua_render(cases: list[tuple[str, int]], tmp_path: Path) -> list[str]:
    harness = tmp_path / "harness.lua"
    harness.write_text(HARNESS, encoding="utf-8")
    data = tmp_path / "cases.json"
    data.write_text(json.dumps([{"source": s, "depth": d} for s, d in cases]), encoding="utf-8")
    result = subprocess.run(
        [PANDOC, "lua", str(harness), str(FILTER), str(data)], capture_output=True, text=True
    )
    assert result.returncode == 0, result.stderr
    return json.loads(result.stdout)


def _pandoc(*args: str, stdin: str | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run([PANDOC, *args], input=stdin, capture_output=True, text=True)


def test_renderer_matches_python(tmp_path: Path) -> None:
    sources = CASES + [p.read_text(encoding="utf-8") for p in EXAMPLES]
    sources += _generated_documents(1500)
    cases = [(s, d) for s in sources for d in range(0, 6)]
    lua = _lua_render(cases, tmp_path)
    mismatches = [
        (source, depth, expected, got)
        for (source, depth), got in zip(cases, lua, strict=True)
        if (expected := render(parse(source), max_depth=depth)) != got
    ]
    assert not mismatches, mismatches[:3]


@pytest.mark.parametrize("example", EXAMPLES, ids=lambda p: p.name)
@pytest.mark.parametrize("depth", [1, 2, 3, 4])
def test_filter_matches_cli_pipeline(example: Path, depth: int) -> None:
    filtered = _pandoc(
        "--lua-filter", str(FILTER), "-M", f"depth={depth}", "-f", "markdown", "-t", "markdown",
        str(example),
    )
    assert filtered.returncode == 0, filtered.stderr
    rendered = render(parse(example.read_text(encoding="utf-8")), max_depth=depth)
    piped = _pandoc("-f", "markdown", "-t", "markdown", stdin=rendered)
    assert filtered.stdout == piped.stdout


def test_tag_line_directly_above_list(tmp_path: Path) -> None:
    source = tmp_path / "doc.3dmd"
    source.write_text("Intro.\n\n{d2}\n- a\n- b\n\n{d1}\n- c{d1}\n- d{d3}\n", encoding="utf-8")
    result = _pandoc("--lua-filter", str(FILTER), "-M", "depth=1", "-t", "markdown", str(source))
    assert result.returncode == 0, result.stderr
    assert result.stdout == "Intro.\n\n- c\n"


def test_crlf_line_endings(tmp_path: Path) -> None:
    source = tmp_path / "doc.3dmd"
    source.write_bytes(b"Intro.\r\n\r\n{d2}\r\n- a\r\n- b{d3}\r\n")
    result = _pandoc("--lua-filter", str(FILTER), "-M", "depth=2", "-t", "markdown", str(source))
    assert result.returncode == 0, result.stderr
    assert result.stdout == "Intro.\n\n- a\n"


def test_depth_from_front_matter(tmp_path: Path) -> None:
    source = tmp_path / "doc.md"
    source.write_text("---\ndepth: 1\n---\n\nShort{d1}, long{d2}.\n", encoding="utf-8")
    result = _pandoc("--lua-filter", str(FILTER), "-t", "plain", str(source))
    assert result.returncode == 0, result.stderr
    assert result.stdout.strip() == "Short."


def test_no_depth_shows_everything(tmp_path: Path) -> None:
    source = tmp_path / "doc.md"
    source.write_text("Short{d1}, long{d9}.\n", encoding="utf-8")
    result = _pandoc("--lua-filter", str(FILTER), "-t", "plain", str(source))
    assert result.stdout.strip() == "Short, long."


def test_stdin_is_rejected() -> None:
    result = _pandoc("--lua-filter", str(FILTER), "-M", "depth=1", "-t", "plain", stdin="Text.")
    assert result.returncode != 0
    assert "cannot read stdin" in result.stderr


def test_invalid_depth_is_rejected(tmp_path: Path) -> None:
    source = tmp_path / "doc.md"
    source.write_text("Text.\n", encoding="utf-8")
    result = _pandoc("--lua-filter", str(FILTER), "-M", "depth=two", "-t", "plain", str(source))
    assert result.returncode != 0
    assert "depth must be a number" in result.stderr
