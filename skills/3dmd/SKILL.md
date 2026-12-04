---
name: 3dmd
description: Write, edit, depth-tag and render 3DMarkdown (.3dmd) documents, which use {depth=N}, {dN} and {sdN}…{e} tags to keep several levels of detail in one Markdown source. Use when a file has the .3dmd extension or contains depth tags, when the user wants one document that renders at several lengths (one-liner, summary, full report, notebook), or when asked to tag, render or inspect a 3dmd document or produce a shorter version of it.
---

# 3DMarkdown (3dmd)

A 3dmd document is Markdown in which content carries a depth. Rendering at
depth N keeps all untagged content and everything tagged N or lower, and drops
the rest. One source therefore yields a one-liner, a summary and a full report.
The output is plain Markdown with every tag removed. The full specification is
`docs/SPEC.md` in the 3dmd repository.

## Syntax

| Construct | Long form | Short form | Applies to |
|---|---|---|---|
| Block tag | `{depth=N}` on its own line | `{dN}` | the next block, up to the next blank line |
| Block span | `{start depth=N}` … `{end}`, each on its own line | `{sdN}` … `{e}` | every block between the markers |
| Trailing inline tag | `text{depth=N}` | `text{dN}` | the text before it, back to the previous tag or the start of its paragraph, list item, heading or table row |
| Inline span | `{start depth=N}text{end}` within text | `{sdN}text{e}` | the text between the markers; may cross paragraphs and nest |

- N is an integer of 1 or more, with no upper limit. Lower numbers are
  shallower (more summarised).
- Untagged content appears at every depth.
- Fenced code, inline code and TeX math (`$…$`, `$$…$$`) are never
  processed; tag-like text inside them stays literal.
- A span with no closing `{e}` runs to the end of the document.
- `.md` and `.3dmd` files are treated the same. Match the long or short form
  the file already uses.

```markdown
## Results

Three variable stars passed all quality cuts{d1}, with periods of 1.0–5.7 d{d2}.

{d2}
All three had false-alarm probabilities below 0.005.

{sd3}
Period–luminosity fits against Gaia DR3 parallaxes ranked pulsation amplitude first.

Colour index came second.
{e}
```

At depth 1 this renders as the heading plus
`Three variable stars passed all quality cuts.` At depth 2 the periods clause
and the false-alarm paragraph are added. At depth 3 both span paragraphs are
added as well.

## Choosing depths

These conventions are suggested, not enforced:

| Depth | Typical use |
|---|---|
| 1 | One-liner, slide bullet, external summary |
| 2 | Short summary, status update, abstract |
| 3 | Methods overview, short report |
| 4 | Full paper section, detailed protocol |
| 5+ | Raw notes, decision log, edge cases |

## Authoring rules

1. Every render must read as a document of its own. Write the shallowest layer
   so it stands alone. Each deeper layer should add detail without the
   shallower text having to change.
2. Leave a heading untagged only if its section has content at every depth.
   If a whole section is deep, tag its heading too, or shallow renders will
   show an empty heading.
3. When tagging an existing document, keep the author's wording. Add summaries
   as new, shallower blocks rather than rewriting the detailed ones.
4. Don't let shallow text refer to content that only exists deeper ("as shown
   in the table below" when the table is depth 4).

## How tags combine

- Inline tags and inline spans work inside block-tagged blocks and block
  spans. Text there shows only when both its block depth and its inline depth
  are within the threshold; untagged text in the block takes the block's depth.
- A block tag inside a block span overrides the span depth for that block.
- To tag one list item or table row, put a trailing tag at the very end of its
  line, after any punctuation: `- LST-11: period 1.9 d.{d2}`. Text after a
  trailing tag keeps the surrounding depth, so a `.` written after the tag
  would stay and join the previous item when this one is dropped.
- In a paragraph, text after the last trailing tag likewise keeps the
  surrounding depth. `A{d1}, B{d3}.` renders as `A.` at depth 1, which suits
  closing punctuation; a clause left there shows at every depth.
- A block tag covers one block, ending at the next blank line. Use a span for
  several paragraphs.

## Verify every edit

Run the CLI as `threedmd`; inside the 3dmd repository, use `uv run threedmd`.

```bash
threedmd inspect doc.3dmd          # depth levels present, blocks per depth
threedmd render -d 1 doc.3dmd      # repeat for each level present
threedmd render -d 99 doc.3dmd | grep -n '{'
```

- Read the render at every level present. Check for orphan headings, dangling
  references and sentences that no longer parse once inline text is dropped.
- The grep shows any braces left at full depth. A malformed tag such as
  `{depth = 2}` or `{d 2}` is not recognised and comes through as text; braces
  in code or math are expected.
- The `inspect` table counts blocks by block-level depth only. Depths used only
  in inline tags appear in its "Depth levels present" line.

## Other commands

- `threedmd render -d N -o out.md doc.3dmd` writes to a file. `--annotate`
  keeps hidden blocks as HTML comments.
- For PDF or other formats, pipe the render to Pandoc:
  `threedmd render -d 2 doc.3dmd | pandoc -f markdown -o summary.pdf`.
  The repository's Lua filter applies the same rules inside Pandoc:
  `pandoc --lua-filter pandoc-filter/threedmd.lua -M depth=2 doc.3dmd -o summary.pdf`.
  It reads the input file itself, so the input can't come from stdin.
- LLM helpers need `pip install 'threedmd[llm]'` and `ANTHROPIC_API_KEY`:
  `autotag` adds tags to plain Markdown, `generate -t N` writes missing depth-N
  summaries, and `repair -d N` smooths transitions in a render. You can
  usually do these tasks directly by editing the file. Run the commands when
  the user asks for them.
