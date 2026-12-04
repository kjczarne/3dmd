# 3DMarkdown (`3dmd`)

> Write once at maximum resolution. Derive all shortform representations for free.

**3DMarkdown** is a lightweight extension of Markdown that adds a *depth axis* to documents. Every block or inline span can be tagged with `{depth=N}`, and a renderer or editor can cut the document at any depth threshold to produce a coherent, standalone output — from a one-line abstract to a full lab notebook — from the same source file.

---

## Motivation

Scientific writing involves producing the same content at many levels of detail: a slide headline, a PI update, a methods section, a full protocol, a raw notebook entry. Today this means copy-pasting and maintaining diverging files. 3DMarkdown treats depth as a first-class property of content, so you write at maximum granularity and derive everything else.

---

## Format

### File extensions

| Extension | Meaning |
|-----------|---------|
| `.md`     | Standard Markdown — depth tags are valid but optional |
| `.3dmd`   | Explicitly depth-tagged Markdown |

Both extensions are treated identically by all tooling.

### Block-level depth tagging

A block starting with `{depth=N}` belongs to layer N and above:

```markdown
## Results

Three variable star candidates passed all photometric quality thresholds.{depth=1}

{depth=2}
Periods ranged from 1.0–5.7 d, with Lomb–Scargle false-alarm probabilities
below 0.005 for all three candidates.

{depth=3}
Full period–luminosity regression against Gaia DR3 parallaxes revealed
pulsation amplitude (feature importance 0.41) and B−V colour index (0.24)
as the dominant classification predictors.
```

### Inline depth tagging

Inline spans use the same syntax within a paragraph:

```markdown
We identified three transit candidates{depth=1}, all with orbital periods < 10 d{depth=2},
of which LST-07 showed a secondary eclipse depth consistent with a stellar companion{depth=3}.
```

### Untagged content

Content without a `{depth=N}` tag renders at **all** depth levels. Use this for headings, figure captions, and any content that should always appear.

### Rendering semantics

`render(doc, max_depth=N)` includes:
- All untagged content
- All blocks/spans tagged with `depth <= N`

Depth does not top-out: you can have as many layers as needed. The last (highest-numbered) layer represents the maximum-detail source.

### Depth conventions (suggested, not enforced)

| Depth | Typical use |
|-------|-------------|
| 1 | One-liner / slide bullet / tweet |
| 2 | Short summary / PI update / abstract sentence |
| 3 | Methods overview / short report |
| 4 | Full paper section |
| 5+ | Lab notebook / raw notes / decision log |

---

## Repository layout

```
threedmd/
├── src/threedmd/         # Core Python library
│   ├── parser.py         # Depth-tag parser (block + inline)
│   ├── renderer.py       # Depth-threshold renderer
│   ├── coherence.py      # LLM-assisted coherence repair (optional)
│   └── cli.py            # CLI entry point
├── pandoc-filter/        # Pandoc Lua filter
│   └── threedmd.lua
├── obsidian-plugin/      # Obsidian plugin (TypeScript)
│   ├── src/main.ts
│   └── manifest.json
├── skills/3dmd/          # Agent skill (SKILL.md) for AI coding agents
├── examples/             # Example .3dmd documents
├── tests/
└── docs/
```

---

## Tooling

### CLI

```bash
# Install (not yet published on PyPI)
pip install "git+https://github.com/kjczarne/3dmd"

# Render at depth ≤ 2
threedmd render --depth 2 experiment.3dmd

# Render to stdout (pipe to pandoc)
threedmd render --depth 2 experiment.3dmd | pandoc -o summary.pdf

# Show all depth levels present in a document
threedmd inspect experiment.3dmd
```

### Pandoc filter (recommended pipeline)

```bash
pandoc --lua-filter pandoc-filter/threedmd.lua -M depth=2 experiment.3dmd -o summary.pdf
```

This integrates cleanly into existing Pandoc/Quarto workflows with no intermediate files. The depth can also be set with a `depth:` field in the YAML front matter; with no depth, everything is shown.

Pandoc's Markdown reader merges a tag line with the block below it, so the filter reads the input files itself and renders them with the same rules as `threedmd render` before Pandoc parses them. As a result:

- The input must be a file, not stdin.
- Run it before any other filter, since it replaces the document body.
- The rendered text is parsed as Pandoc `markdown`. For another flavour, add `-M threedmd-from=gfm` (or any other Pandoc input format).

### Obsidian plugin

The plugin is not yet in the community plugin directory. To install it manually, build it with `make plugin` (needs Node.js and npm), copy `main.js`, `manifest.json` and `styles.css` from `obsidian-plugin/` to `<vault>/.obsidian/plugins/threedmd/`, and enable **3DMarkdown** under *Settings → Community plugins*. The plugin adds:

- Commands to change the depth: **Increase depth level** (`Ctrl+Shift+→`), **Decrease depth level** (`Ctrl+Shift+←`), **Set depth level…** and **Reset depth (show all)**. The status bar shows the current depth.
- In live preview, content beyond the selected depth is **dimmed**.
- In reading view, blocks beyond the selected depth **collapse** to a faint line that expands on hover, and inline text beyond it is **hidden**.

![obsidian-plugin](static/demo_obsidian_plugin.gif)

### Agent skill

[`skills/3dmd/SKILL.md`](skills/3dmd/SKILL.md) is an [Agent Skill](https://agentskills.io) that teaches AI agents (Claude Code and other compatible tools) the 3dmd syntax, how tags combine and how to check a document by rendering it. To install it for Claude Code, link it into your skills folder:

```bash
# All projects
mkdir -p ~/.claude/skills && ln -s /path/to/3dmd/skills/3dmd ~/.claude/skills/3dmd

# One project (run from that project's root)
mkdir -p .claude/skills && ln -s /path/to/3dmd/skills/3dmd .claude/skills/3dmd
```

---

## LLM-assisted authoring

The `threedmd` library exposes optional Anthropic API integration for:

| Task | Command |
|------|---------|
| Auto-tag an existing document | `threedmd autotag experiment.md` |
| Generate missing lower-depth summaries | `threedmd generate --target-depth 1 experiment.3dmd` |
| Coherence repair after rendering | `threedmd repair --depth 2 experiment.3dmd` |

Install with the `llm` extra, `pip install "threedmd[llm] @ git+https://github.com/kjczarne/3dmd"`, and set `ANTHROPIC_API_KEY` in your environment. All LLM calls are optional; the core renderer has zero external dependencies.

---

## Comparison with prior art

| System | Multi-output | Depth tagging | Inline granularity | Coherence repair |
|--------|-------------|---------------|--------------------|------------------|
| DITA | ✅ | ✅ (audience attr) | ⚠️ block-only | ❌ |
| Pandoc/Quarto | ✅ (format) | ⚠️ profile-based | ❌ | ❌ |
| TreeWriter | ⚠️ | ✅ (AI-assisted) | ❌ | ⚠️ |
| **3DMarkdown** | ✅ | ✅ | ✅ | LLM-assisted ✅ |

---

## Status

Version 1.0.0, implementing version 1.0 of the [specification](docs/SPEC.md).

- **Python library and CLI** (`render`, `inspect`): complete; the parser and renderer are covered by the test suite. Not yet published on PyPI; install from GitHub as shown under [CLI](#cli).
- **Pandoc filter:** gives the same output as the CLI, which the test suite checks when Pandoc is installed. The input must be a file.
- **Obsidian plugin:** works, but has to be built from source; it is not yet in the community plugin directory. In a few cases it applies inline tags differently from the specification:
  - In live preview, a trailing tag reaches back only to the start of its line. In reading view, it reaches back only to the nearest formatting, such as bold text or a link.
  - In reading view, an inline span does not carry over into the next paragraph.
  - Tag-like text inside code or math may be treated as a tag instead of being left alone.
- **LLM helpers** (`autotag`, `generate`, `repair`): optional, and not covered by the test suite.
- **Agent skill:** new in 1.0.0.

Contributions are welcome: open an issue or a pull request.

---

## License

MIT
