--[[
threedmd.lua — Pandoc Lua filter for 3DMarkdown depth filtering
================================================================

Usage:
    pandoc --lua-filter threedmd.lua -M depth=2 input.3dmd -o output.pdf
    pandoc --lua-filter threedmd.lua -M depth=2 input.3dmd -o output.md

The filter renders the document at the depth given by the `depth` metadata
value (from -M or YAML front matter) with the same rules as `threedmd render`
(see docs/SPEC.md). Without a depth, everything is shown.

Why the filter reads the input files itself
-------------------------------------------
Pandoc's Markdown reader merges a tag line with the block below it (a list
directly under `{d2}` becomes paragraph text), so depth tags cannot be applied
to the parsed document. Instead the filter reads the input files again,
renders their source text at the requested depth with a port of the reference
parser (src/threedmd/parser.py and renderer.py), and parses the result.
As a consequence:

  * Input must come from files, not stdin.
  * Run this filter before any other filter: it replaces the document body.
  * The rendered text is parsed as Pandoc `markdown`. For another Markdown
    flavour, name it with -M threedmd-from=FORMAT (for example gfm).

Keep this file in step with the Python implementation;
tests/test_pandoc_filter.py compares the two.
--]]

-- ---------------------------------------------------------------------------
-- String helpers
-- ---------------------------------------------------------------------------

local function trim(s)
  return s:match("^%s*(.-)%s*$")
end

-- Split on "\n", keeping empty lines (like Python's str.split("\n")).
local function split_lines(text)
  local lines, start = {}, 1
  while true do
    local nl = text:find("\n", start, true)
    if not nl then
      lines[#lines + 1] = text:sub(start)
      return lines
    end
    lines[#lines + 1] = text:sub(start, nl - 1)
    start = nl + 1
  end
end

local function replace_plain(s, old, new)
  local out, start = {}, 1
  while true do
    local i, j = s:find(old, start, true)
    if not i then break end
    out[#out + 1] = s:sub(start, i - 1)
    out[#out + 1] = new
    start = j + 1
  end
  out[#out + 1] = s:sub(start)
  return table.concat(out)
end

-- True when a blank line ("\n" followed by optional spaces/tabs and "\n")
-- starts at position i.
local function blank_line_at(text, i)
  return text:sub(i, i) == "\n" and text:find("^[ \t]*\n", i + 1) ~= nil
end

-- ---------------------------------------------------------------------------
-- Verbatim regions: fenced code, inline code, TeX math
-- ---------------------------------------------------------------------------

-- Fenced code block opening at line start i: ``` or ~~~ (3+), the rest of the
-- line, then the first later line starting with the same fence. Returns the
-- index of the last fence character, or nil.
local function match_fence(text, i)
  local run = text:match("^`+", i) or text:match("^~+", i)
  if not run or #run < 3 then return nil end
  local first_nl = text:find("\n", i + #run, true)
  if not first_nl then return nil end
  for k = #run, 3, -1 do
    local close = text:find("\n" .. run:sub(1, k), first_nl + 1, true)
    if close then return close + k end
  end
  return nil
end

-- Inline code span at i: a backtick run closed by a run of the same length,
-- not crossing a blank line.
local function match_code_span(text, i)
  local prev = text:sub(i - 1, i - 1)
  if i > 1 and (prev == "`" or prev == "\\") then return nil end
  local n = #text:match("^`+", i)
  local k = i + n
  while k <= #text do
    local c = text:sub(k, k)
    if c == "`" then
      local m = #text:match("^`+", k)
      if m == n then return k + n - 1 end
      k = k + m
    elseif blank_line_at(text, k) then
      return nil
    else
      k = k + 1
    end
  end
  return nil
end

-- TeX math at i, delimited as Pandoc reads it: $$…$$, or $…$ where the
-- opening $ is not followed by a space and the closing $ is not preceded by a
-- space or followed by a digit.
local function match_math(text, i)
  local prev = text:sub(i - 1, i - 1)
  if i > 1 and (prev == "\\" or prev == "$") then return nil end
  if text:sub(i + 1, i + 1) == "$" then
    local k = i + 2
    while k <= #text do
      local c = text:sub(k, k)
      if c == "$" then
        if k > i + 2 and text:sub(k + 1, k + 1) == "$" then return k + 1 end
        return nil
      elseif blank_line_at(text, k) then
        return nil
      end
      k = k + 1
    end
    return nil
  end
  local nxt = text:sub(i + 1, i + 1)
  if nxt == "" or nxt:match("%s") then return nil end
  local k = i + 1
  while k <= #text do
    local c = text:sub(k, k)
    if c == "$" then
      if k == i + 1 then return nil end
      local before, after = text:sub(k - 1, k - 1), text:sub(k + 1, k + 1)
      if before:match("%s") or before == "\\" or after:match("%d") then return nil end
      return k
    elseif c == "\\" then
      local d = text:sub(k + 1, k + 1)
      if d == "" or d == "\n" then return nil end
      k = k + 2
    elseif blank_line_at(text, k) then
      return nil
    else
      k = k + 1
    end
  end
  return nil
end

local function next_line_start(text, i)
  if i > #text then return nil end
  if i == 1 or text:sub(i - 1, i - 1) == "\n" then return i end
  local nl = text:find("\n", i, true)
  if nl and nl < #text then return nl + 1 end
  return nil
end

-- Replace every region found by `match_at` (tried at each candidate position
-- from `next_candidate`) with a placeholder token recorded in `vault`.
local function protect(text, vault, match_at, next_candidate)
  local out, pos = {}, 1
  local i = next_candidate(text, 1)
  while i do
    local e = match_at(text, i)
    if e then
      local token = "\0VERBATIM" .. (#vault + 1) .. "\0"
      vault[#vault + 1] = { token, text:sub(i, e) }
      out[#out + 1] = text:sub(pos, i - 1)
      out[#out + 1] = token
      pos = e + 1
      i = next_candidate(text, e + 1)
    else
      i = next_candidate(text, i + 1)
    end
  end
  out[#out + 1] = text:sub(pos)
  return table.concat(out)
end

local function protect_verbatim(text, vault)
  text = protect(text, vault, match_fence, next_line_start)
  text = protect(text, vault, match_code_span, function(t, i) return t:find("`", i, true) end)
  text = protect(text, vault, match_math, function(t, i) return t:find("$", i, true) end)
  return text
end

local function restore_verbatim(text, vault)
  if not text:find("\0", 1, true) then return text end
  -- Newest first: a later region (math) may contain an earlier token (code).
  for i = #vault, 1, -1 do
    text = replace_plain(text, vault[i][1], vault[i][2])
  end
  return text
end

-- True when the whole of `s` is one fenced code block.
local function is_fence_block(s)
  local c = s:sub(1, 1)
  if c ~= "`" and c ~= "~" then return false end
  local open = #s:match("^" .. c .. "+")
  local close = #(s:match(c .. "+$") or "")
  local close_nl = #s - close
  if open < 3 or close < 3 or close > open or s:sub(close_nl, close_nl) ~= "\n" then
    return false
  end
  local first_nl = s:find("\n", 1, true)
  return first_nl < close_nl
end

-- ---------------------------------------------------------------------------
-- Block structure
-- ---------------------------------------------------------------------------

local function span_start_depth(line)
  local d = line:match("^[ \t]*{start[ \t]+depth=(%d+)}[ \t]*$") or line:match("^[ \t]*{sd(%d+)}[ \t]*$")
  return d and tonumber(d)
end

local function is_span_end(line)
  return line:match("^[ \t]*{end}[ \t]*$") ~= nil or line:match("^[ \t]*{e}[ \t]*$") ~= nil
end

local function is_block_tag_line(line)
  return line:match("^[ \t]*{depth=%d+}[ \t]*$") ~= nil or line:match("^[ \t]*{d%d+}[ \t]*$") ~= nil
end

-- Expand {start depth=N}/{sdN} … {end}/{e} block spans into per-block
-- {depth=N} tags (§3.2).
local function normalize_span_tags(text)
  local result, active, at_block_start = {}, nil, true
  for _, line in ipairs(split_lines(text)) do
    local d = span_start_depth(line)
    if d then
      active, at_block_start = d, true
    elseif is_span_end(line) then
      if active then
        active, at_block_start = nil, true
      else
        result[#result + 1] = line -- no block span open: inline close
      end
    elseif active then
      if trim(line) == "" then
        at_block_start = true
        result[#result + 1] = line
      elseif is_block_tag_line(line) then
        -- A block's own tag overrides the span depth for that block.
        result[#result + 1] = line
        at_block_start = false
      else
        if at_block_start then
          result[#result + 1] = "{depth=" .. active .. "}"
          at_block_start = false
        end
        result[#result + 1] = line
      end
    else
      result[#result + 1] = line
    end
  end
  return table.concat(result, "\n")
end

-- A block tag line at line start i, followed by a newline. Returns the depth
-- and the position where the tagged block begins.
local function block_tag_at(text, i)
  local d, body = text:match("^[ \t]*{depth=(%d+)}[ \t]*\n()", i)
  if not d then d, body = text:match("^[ \t]*{d(%d+)}[ \t]*\n()", i) end
  if d then return tonumber(d), body end
end

-- A tagged block ends at a blank line, at a line starting with a block tag,
-- or at the end of the text.
local function block_end(text, from)
  local best = #text + 1
  for _, pattern in ipairs({ "\n\n", "\n[ \t]*{d%d+}", "\n[ \t]*{depth=%d+}" }) do
    local p = text:find(pattern, from)
    if p and p < best then best = p end
  end
  return best
end

local function add_paragraphs(text, blocks)
  local start = 1
  while true do
    local i, j = text:find("\n\n+", start)
    local para = trim(text:sub(start, (i or #text + 1) - 1))
    if para ~= "" then blocks[#blocks + 1] = { text = para } end
    if not i then return end
    start = j + 1
  end
end

local function split_blocks(text)
  local blocks, last = {}, 1
  local i = next_line_start(text, 1)
  while i do
    local depth, body = block_tag_at(text, i)
    if depth then
      add_paragraphs(text:sub(last, i - 1), blocks)
      local e = block_end(text, body)
      blocks[#blocks + 1] = { text = trim(text:sub(body, e - 1)), depth = depth }
      last = e
      i = next_line_start(text, e)
    else
      i = next_line_start(text, i + 1)
    end
  end
  add_paragraphs(text:sub(last), blocks)
  return blocks
end

-- ---------------------------------------------------------------------------
-- Inline markers
-- ---------------------------------------------------------------------------

-- Does `line` start its own Markdown element (list item, ATX heading, table
-- row, optionally inside a blockquote)? Second result: is it a heading?
local function element_line(line)
  local k = line:match("^[ \t]*()")
  while line:sub(k, k) == ">" do
    k = k + 1
    local c = line:sub(k, k)
    if c == " " or c == "\t" then k = k + 1 end
  end
  local hashes = line:match("^#+", k)
  if hashes then
    local after = line:sub(k + #hashes, k + #hashes)
    local heading = #hashes <= 6 and (after == "" or after == " " or after == "\t")
    return heading, heading
  end
  if line:find("^[%-%*%+][ \t]", k) or line:sub(k, k) == "|" then return true, false end
  local digits = line:match("^%d+", k)
  if digits and #digits <= 9 and line:find("^[.)][ \t]", k + #digits) then return true, false end
  return false, false
end

-- Positions of the newlines that separate one element from the next: before
-- a list item, heading or table row, and after a heading (§3.4).
local function element_starts(raw)
  local starts, offset, after_heading = {}, 1, false
  for _, line in ipairs(split_lines(raw)) do
    local is_element, is_heading = element_line(line)
    if offset > 1 and (is_element or after_heading) then starts[#starts + 1] = offset - 1 end
    after_heading = is_heading
    offset = offset + #line + 1
  end
  return starts
end

-- The leftmost inline marker at or after pos: start, end, kind, depth.
local function next_marker(raw, pos)
  local i = raw:find("{", pos, true)
  while i do
    local d, e = raw:match("^{depth=(%d+)}()", i)
    if not d then d, e = raw:match("^{d(%d+)}()", i) end
    if d then return i, e - 1, "trail", tonumber(d) end
    d, e = raw:match("^{start[ \t]+depth=(%d+)}()", i)
    if not d then d, e = raw:match("^{sd(%d+)}()", i) end
    if d then return i, e - 1, "open", tonumber(d) end
    e = raw:match("^{end}()", i) or raw:match("^{e}()", i)
    if e then return i, e - 1, "close" end
    i = raw:find("{", i + 1, true)
  end
end

-- Split a block into spans of {text, depth}. `entry_depth` is an inline span
-- left open by the previous block; the second result is the one left open
-- at the end of this block.
local function parse_inline(raw, entry_depth)
  local spans, stack, pos = {}, {}, 1
  if entry_depth then stack[1] = entry_depth end
  local starts = element_starts(raw)

  local function add(text, depth)
    if text ~= "" then spans[#spans + 1] = { text = text, depth = depth } end
  end

  local s, e, kind, depth = next_marker(raw, pos)
  while s do
    if kind == "trail" then
      -- The tag reaches back to the previous marker or to the start of the
      -- current element, whichever is closer.
      local start = pos
      for _, b in ipairs(starts) do
        if b > start and b < s then start = b end
      end
      add(raw:sub(pos, start - 1), stack[#stack])
      add(raw:sub(start, s - 1), depth)
    elseif kind == "open" then
      add(raw:sub(pos, s - 1), stack[#stack])
      stack[#stack + 1] = depth
    else
      add(raw:sub(pos, s - 1), stack[#stack])
      stack[#stack] = nil
    end
    pos = e + 1
    s, e, kind, depth = next_marker(raw, pos)
  end
  add(raw:sub(pos), stack[#stack])
  return spans, stack[#stack]
end

-- ---------------------------------------------------------------------------
-- Parse and render
-- ---------------------------------------------------------------------------

local function parse(source)
  local vault = {}
  local normalized = normalize_span_tags(protect_verbatim(source, vault))
  local blocks, inline_depth = {}, nil
  for _, b in ipairs(split_blocks(normalized)) do
    local raw = restore_verbatim(b.text, vault)
    if is_fence_block(trim(raw)) then
      blocks[#blocks + 1] = { raw = raw, depth = b.depth, spans = {} }
    else
      local spans
      spans, inline_depth = parse_inline(b.text, inline_depth)
      local has_inline = next_marker(b.text, 1) ~= nil
      for _, span in ipairs(spans) do
        span.text = restore_verbatim(span.text, vault)
        if span.depth then has_inline = true end
      end
      blocks[#blocks + 1] = { raw = raw, depth = b.depth, spans = has_inline and spans or {} }
    end
  end
  return blocks
end

local function render(blocks, max_depth)
  local out = {}
  for _, block in ipairs(blocks) do
    if not (block.depth and block.depth > max_depth) then
      if #block.spans == 0 then
        out[#out + 1] = block.raw
      else
        local parts = {}
        for _, span in ipairs(block.spans) do
          if not span.depth or span.depth <= max_depth then parts[#parts + 1] = span.text end
        end
        local text = trim(table.concat(parts))
        if text ~= "" then out[#out + 1] = text end
      end
    end
  end
  return table.concat(out, "\n\n")
end

-- Exposed so tests can run the renderer through `pandoc lua`.
threedmd_render = function(source, max_depth)
  return render(parse(source), max_depth)
end

-- ---------------------------------------------------------------------------
-- Filter
-- ---------------------------------------------------------------------------

local function read_inputs()
  local parts = {}
  for _, path in ipairs(PANDOC_STATE.input_files) do
    if path == "-" then
      error("threedmd.lua cannot read stdin; pass the input as a file, "
        .. "or use: threedmd render -d N FILE | pandoc ...", 0)
    end
    local f, err = io.open(path, "rb")
    if not f then error("threedmd.lua: cannot read " .. err, 0) end
    parts[#parts + 1] = f:read("a")
    f:close()
  end
  -- Pandoc joins multiple inputs with a blank line.
  return (table.concat(parts, "\n\n"):gsub("\r\n?", "\n"))
end

local function Pandoc(doc)
  local max_depth = math.huge
  if doc.meta.depth ~= nil then
    local value = pandoc.utils.stringify(doc.meta.depth)
    max_depth = tonumber(value)
    if not max_depth then error("threedmd.lua: depth must be a number, got '" .. value .. "'", 0) end
  end
  local from = "markdown"
  if doc.meta["threedmd-from"] ~= nil then
    from = pandoc.utils.stringify(doc.meta["threedmd-from"])
  end
  local rendered = render(parse(read_inputs()), max_depth)
  local result = pandoc.read(rendered, from, PANDOC_READER_OPTIONS)
  return pandoc.Pandoc(result.blocks, doc.meta)
end

return { { Pandoc = Pandoc } }
