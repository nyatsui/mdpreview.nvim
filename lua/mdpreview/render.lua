--- Pure-Lua terminal Markdown renderer (zero external dependencies).
--- Features:
---   - CJK-aware box-drawing GFM tables with alignment & narrow-pane wrapping
---   - H1-H6 headings with TOC metadata extraction
---   - Fenced code blocks with language headers, Tree-sitter span metadata, & external renderer hooks
---   - Inline & display LaTeX math prettification (Unicode fallback or external utftex)
---   - GitHub Alerts, blockquotes, nested lists, task checkboxes, images, inline formatting
---   - Configurable page_width with optional centering (inspired by sinelaw/fresh)
local Math = require('mdpreview.math')

local M = {}

local function dwidth(s)
  return vim.fn.strdisplaywidth(s or '')
end

local function utf8_chars(s)
  local chars = {}
  local i, len = 1, #s
  while i <= len do
    local b = s:byte(i)
    local step = 1
    if b >= 0xF0 then
      step = 4
    elseif b >= 0xE0 then
      step = 3
    elseif b >= 0xC0 then
      step = 2
    end
    table.insert(chars, s:sub(i, math.min(len, i + step - 1)))
    i = i + step
  end
  return chars
end

local function wrap_text(text, max_w)
  max_w = math.max(4, tonumber(max_w) or 80)
  text = tostring(text or '')
  if text == '' or dwidth(text) <= max_w then
    return { text }
  end
  local out, cur, cur_w = {}, {}, 0
  for _, ch in ipairs(utf8_chars(text)) do
    local cw = dwidth(ch)
    if cur_w + cw > max_w and #cur > 0 then
      local break_at
      for k = #cur, math.max(1, #cur - 12), -1 do
        if cur[k] == ' ' then
          break_at = k
          break
        end
      end
      if break_at and break_at > 1 then
        table.insert(out, table.concat(cur, '', 1, break_at - 1))
        local rest, rw = {}, 0
        for k = break_at + 1, #cur do
          table.insert(rest, cur[k])
          rw = rw + dwidth(cur[k])
        end
        cur, cur_w = rest, rw
      else
        table.insert(out, table.concat(cur))
        cur, cur_w = {}, 0
      end
      if ch == ' ' and #cur == 0 then
        goto continue
      end
    end
    table.insert(cur, ch)
    cur_w = cur_w + cw
    ::continue::
  end
  if #cur > 0 or #out == 0 then
    table.insert(out, table.concat(cur))
  end
  return out
end

local function parse_inline(raw, pfx)
  raw = tostring(raw or '')
  -- CommonMark hard line break: trailing single unescaped backslash at EOL
  if raw:sub(-1) == '\\' and raw:sub(-2) ~= '\\\\' then
    raw = raw:sub(1, -2)
  end
  local out, spans = {}, {}
  local pos, i, len = 0, 1, #raw

  local function emit(str, hl)
    if str == '' then
      return
    end
    table.insert(out, str)
    local s = pos
    pos = pos + #str
    if hl then
      table.insert(spans, { s = s, e = pos, hl = hl })
    end
  end

  while i <= len do
    local c = raw:sub(i, i)
    if c == '\\' and i < len and raw:sub(i + 1, i + 1):match('[\\`*_{}%[%]%(%)#+%-%.!|~$]') then
      emit(raw:sub(i + 1, i + 1))
      i = i + 2
    elseif c == '`' then
      local ticks = raw:match('^(`+)', i)
      local close = raw:find(ticks, i + #ticks, true)
      if close then
        emit(raw:sub(i + #ticks, close - 1), pfx .. 'Code')
        i = close + #ticks
      else
        emit(ticks)
        i = i + #ticks
      end
    elseif c == '$' and raw:sub(i + 1, i + 1) ~= '$' then
      -- Inline LaTeX math: $...$ (also allows inner spaces like `$ \varepsilon > 0 $`,
      -- while avoiding prose currency like `$100 and $200`).
      local close = raw:find('$', i + 1, true)
      if close and close > i + 1 and raw:sub(close - 1, close - 1) ~= '\\' then
        local inner = raw:sub(i + 1, close - 1)
        local trimmed_inner = vim.trim(inner)
        local looks_currency = trimmed_inner:match('^%d[%d,%.]*%s+[A-Za-z]')
          or trimmed_inner:match('^%d[%d,%.]*%s+[^%+%-%*%/%=<>\\^_|]')
        if trimmed_inner ~= '' and not looks_currency then
          emit(Math.prettify(trimmed_inner), pfx .. 'Math')
          i = close + 1
        else
          emit('$')
          i = i + 1
        end
      else
        emit('$')
        i = i + 1
      end
    elseif c == '!' and raw:sub(i + 1, i + 1) == '[' then
      local close_b = raw:find(']', i + 2, true)
      if close_b and raw:sub(close_b + 1, close_b + 1) == '(' then
        local close_p = raw:find(')', close_b + 2, true)
        if close_p then
          local alt = raw:sub(i + 2, close_b - 1)
          local url = vim.trim(raw:sub(close_b + 2, close_p - 1))
          emit('🖼 ' .. (alt ~= '' and alt or 'image'), pfx .. 'Image')
          if url ~= '' then
            emit(' (' .. url .. ')', pfx .. 'LinkUrl')
          end
          i = close_p + 1
          goto next_char
        end
      end
      emit(c)
      i = i + 1
    elseif c == '[' then
      local close_b = raw:find(']', i + 1, true)
      if close_b and raw:sub(close_b + 1, close_b + 1) == '(' then
        local close_p = raw:find(')', close_b + 2, true)
        if close_p then
          local label = raw:sub(i + 1, close_b - 1)
          local url = vim.trim(raw:sub(close_b + 2, close_p - 1))
          local display = label ~= '' and label or url
          emit(display, pfx .. 'Link')
          if url ~= '' and url ~= display and not url:match('^file:///') then
            emit(' (' .. url .. ')', pfx .. 'LinkUrl')
          end
          i = close_p + 1
          goto next_char
        end
      end
      emit(c)
      i = i + 1
    elseif raw:sub(i, i + 1) == '**' then
      local close = raw:find('**', i + 2, true)
      if close and close > i + 2 then
        emit(raw:sub(i + 2, close - 1), pfx .. 'Bold')
        i = close + 2
      else
        emit('**')
        i = i + 2
      end
    elseif raw:sub(i, i + 1) == '__' and (i == 1 or not raw:sub(i - 1, i - 1):match('[%w_]')) then
      local close = raw:find('__', i + 2, true)
      if close and close > i + 2 and (close + 2 > len or not raw:sub(close + 2, close + 2):match('[%w_]')) then
        emit(raw:sub(i + 2, close - 1), pfx .. 'Bold')
        i = close + 2
      else
        emit('__')
        i = i + 2
      end
    elseif raw:sub(i, i + 1) == '~~' then
      local close = raw:find('~~', i + 2, true)
      if close and close > i + 2 then
        emit(raw:sub(i + 2, close - 1), pfx .. 'Strike')
        i = close + 2
      else
        emit('~~')
        i = i + 2
      end
    elseif c == '*' and i < len and raw:sub(i + 1, i + 1) ~= ' ' and raw:sub(i + 1, i + 1) ~= '*' then
      local close = raw:find('*', i + 1, true)
      if close and close > i + 1 and raw:sub(close - 1, close - 1) ~= ' ' then
        emit(raw:sub(i + 1, close - 1), pfx .. 'Italic')
        i = close + 1
      else
        emit('*')
        i = i + 1
      end
    else
      local next_sp = raw:find('[\\`!%[*_~$]', i + 1)
      if next_sp then
        emit(raw:sub(i, next_sp - 1))
        i = next_sp
      else
        emit(raw:sub(i))
        break
      end
    end
    ::next_char::
  end
  return table.concat(out), spans
end

local function split_table_row(line)
  local s = vim.trim(line or '')
  if not s:find('|', 1, true) then
    return nil
  end
  if s:sub(1, 1) == '|' then
    s = s:sub(2)
  end
  if s:sub(-1) == '|' and s:sub(-2) ~= '\\|' then
    s = s:sub(1, -2)
  end
  local cells, buf, in_code = {}, {}, false
  local i, len = 1, #s
  while i <= len do
    local ch = s:sub(i, i)
    if ch == '\\' and i < len and s:sub(i + 1, i + 1) == '|' then
      table.insert(buf, '|')
      i = i + 2
    elseif ch == '`' then
      in_code = not in_code
      table.insert(buf, ch)
      i = i + 1
    elseif ch == '|' and not in_code then
      table.insert(cells, vim.trim(table.concat(buf)))
      buf = {}
      i = i + 1
    else
      table.insert(buf, ch)
      i = i + 1
    end
  end
  table.insert(cells, vim.trim(table.concat(buf)))
  return #cells >= 1 and cells or nil
end

local function parse_table_sep(line)
  local cells = split_table_row(line)
  if not cells or #cells == 0 then
    return nil
  end
  local aligns = {}
  for _, c in ipairs(cells) do
    local t = vim.trim(c)
    if not t:match('^:?%-+:?$') then
      return nil
    end
    local l, r = t:sub(1, 1) == ':', t:sub(-1) == ':'
    table.insert(aligns, (l and r) and 'center' or (r and 'right' or 'left'))
  end
  return aligns
end

local function pad_cell(text, target_w, align)
  local gap = math.max(0, target_w - dwidth(text))
  if align == 'right' then
    return string.rep(' ', gap) .. text, gap
  elseif align == 'center' then
    local left = math.floor(gap / 2)
    return string.rep(' ', left) .. text .. string.rep(' ', gap - left), left
  end
  return text .. string.rep(' ', gap), 0
end

local ALERTS = {
  NOTE = { label = 'NOTE', icon = 'ℹ ', hl = 'AlertNote' },
  TIP = { label = 'TIP', icon = '✦ ', hl = 'AlertTip' },
  IMPORTANT = { label = 'IMPORTANT', icon = '❗', hl = 'AlertImportant' },
  WARNING = { label = 'WARNING', icon = '⚠ ', hl = 'AlertWarn' },
  CAUTION = { label = 'CAUTION', icon = '✖ ', hl = 'AlertCaution' },
}

--- Render raw Markdown lines into preview lines, highlights, source_map, headings, and code_blocks.
---@param raw_lines string[]
---@param width integer
---@param opts? { page_width?: integer|nil, hl_prefix?: string, base_dir?: string, math_style?: 'compact'|'stacked', table_row_separator?: boolean|'auto', ext_render?: fun(lang:string, code:string, avail_w:integer):string[]|nil, math_image?: fun(expr:string, max_cols:integer):table|nil, local_image?: fun(src:string, max_cols:integer):table|nil }
---@return { lines:string[], hls:table[], source_map:integer[], headings:table[], code_blocks:table[], math_blocks:table[], media_blocks:table[] }
function M.render_lines(raw_lines, width, opts)
  opts = opts or {}
  local pfx = opts.hl_prefix or 'MdPreview'
  local win_w = math.max(24, tonumber(width) or 80)
  local page_w = opts.page_width and math.max(32, math.min(win_w - 2, opts.page_width)) or (win_w - 2)
  local left_margin = 1
  if opts.page_width and win_w - page_w >= 4 then
    left_margin = math.floor((win_w - page_w) / 2)
  end
  local pad = string.rep(' ', left_margin)
  local avail_w = math.max(24, page_w)

  local lines, hls, source_map = {}, {}, {}
  local headings, code_blocks, math_blocks = {}, {}, {}

  local function add_line(s, src_lnum, whole_hl)
    local row = #lines
    local full = s == '' and '' or (pad .. s)
    table.insert(lines, full)
    table.insert(source_map, src_lnum)
    if whole_hl and #full > 0 then
      table.insert(hls, { row, #pad, #full, whole_hl })
    end
    return row
  end

  local function add_hl(row, s, e, hl)
    if hl and e > s then
      table.insert(hls, { row, s, e, hl })
    end
  end

  local function emit_inline(prefix, raw_body, src_lnum, prefix_hl, base_hl)
    local plain, spans = parse_inline(raw_body, pfx)
    local row = add_line(prefix .. plain, src_lnum, base_hl)
    if prefix_hl and #prefix > 0 then
      add_hl(row, #pad, #pad + #prefix, prefix_hl)
    end
    local body_off = #pad + #prefix
    for _, sp in ipairs(spans) do
      add_hl(row, body_off + sp.s, body_off + sp.e, sp.hl)
    end
    return row
  end

  local function render_table(header_cells, aligns, body_rows, start_src, end_src)
    local ncols = math.max(#header_cells, #aligns)
    for _, r in ipairs(body_rows) do
      ncols = math.max(ncols, #r)
    end
    local function norm_row(cells)
      local out = {}
      for c = 1, ncols do
        local plain, spans = parse_inline(cells[c] or '', pfx)
        out[c] = { text = plain, spans = spans, w = dwidth(plain) }
      end
      return out
    end
    local hrow = norm_row(header_cells)
    local brows = {}
    for _, r in ipairs(body_rows) do
      table.insert(brows, norm_row(r))
    end
    local col_w = {}
    for c = 1, ncols do
      col_w[c] = math.max(3, hrow[c].w)
    end
    for _, r in ipairs(brows) do
      for c = 1, ncols do
        col_w[c] = math.max(col_w[c], r[c].w)
      end
    end
    local sum_w = 0
    for c = 1, ncols do
      sum_w = sum_w + col_w[c]
    end
    local budget = math.max(ncols * 4, avail_w - (ncols * 3 + 1))
    while sum_w > budget do
      local wc, ww = 1, col_w[1]
      for c = 2, ncols do
        if col_w[c] > ww then
          wc, ww = c, col_w[c]
        end
      end
      if ww <= 4 then
        break
      end
      col_w[wc] = ww - 1
      sum_w = sum_w - 1
    end
    local function border(l, m, r_ch, h_ch)
      h_ch = h_ch or '─'
      local segs = {}
      for c = 1, ncols do
        table.insert(segs, string.rep(h_ch, col_w[c] + 2))
      end
      return l .. table.concat(segs, m) .. r_ch
    end
    local wrapped_brows = {}
    local any_wrapped = false
    for _, r in ipairs(brows) do
      local wrow = {}
      for c = 1, ncols do
        wrow[c] = wrap_text(r[c].text, col_w[c])
        if #wrow[c] > 1 then
          any_wrapped = true
        end
      end
      table.insert(wrapped_brows, wrow)
    end
    local show_row_sep = opts.table_row_separator == true
      or (opts.table_row_separator == 'auto' and any_wrapped)

    local function emit_row(cells, src_lnum, is_header, pre_wrapped)
      local wrapped, max_h = {}, 1
      for c = 1, ncols do
        wrapped[c] = pre_wrapped and pre_wrapped[c] or wrap_text(cells[c].text, col_w[c])
        max_h = math.max(max_h, #wrapped[c])
      end
      for sub = 1, max_h do
        local parts, cspans = { '│' }, {}
        local cur_byte = #pad + #'│'
        for c = 1, ncols do
          local chunk = wrapped[c][sub] or ''
          local padded, lead = pad_cell(chunk, col_w[c], aligns[c] or 'left')
          local seg = ' ' .. padded .. ' '
          table.insert(parts, seg)
          local ts = cur_byte + 1 + lead
          if is_header and #chunk > 0 then
            table.insert(cspans, { s = ts, e = ts + #chunk, hl = pfx .. 'TableHead' })
          elseif max_h == 1 and #cells[c].spans > 0 then
            for _, sp in ipairs(cells[c].spans) do
              table.insert(cspans, { s = ts + sp.s, e = ts + sp.e, hl = sp.hl })
            end
          end
          cur_byte = cur_byte + #seg
          table.insert(parts, '│')
          table.insert(cspans, { s = cur_byte, e = cur_byte + #'│', hl = pfx .. 'TableBorder' })
          cur_byte = cur_byte + #'│'
        end
        local row = add_line(table.concat(parts), src_lnum)
        add_hl(row, #pad, #pad + #'│', pfx .. 'TableBorder')
        for _, sp in ipairs(cspans) do
          add_hl(row, sp.s, sp.e, sp.hl)
        end
      end
    end
    add_line(border('┌', '┬', '┐'), start_src, pfx .. 'TableBorder')
    emit_row(hrow, start_src, true)
    -- Heavy horizontal rule directly below header row (┝━┿━┥)
    add_line(border('┝', '┿', '┥', '━'), start_src + 1, pfx .. 'TableBorder')
    for idx, r in ipairs(brows) do
      local rsrc = math.min(end_src, start_src + 1 + idx)
      emit_row(r, rsrc, false, wrapped_brows[idx])
      if show_row_sep and idx < #brows then
        add_line(border('├', '┼', '┤'), rsrc, pfx .. 'TableBorder')
      end
    end
    add_line(border('└', '┴', '┘'), end_src, pfx .. 'TableBorder')
  end

  local function emit_framed_block(label_text, body_lines, start_src, end_src, body_hl, lang_for_ts, block_opts)
    block_opts = block_opts or {}
    local is_math = block_opts.is_math == true
    local hpad = is_math and ' ' or ''
    local label = label_text ~= '' and (' ' .. label_text .. ' ') or ''
    local label_w = dwidth(label)
    local max_inner = math.max(16, avail_w - 4)
    local max_body_w = 0
    for _, bl in ipairs(body_lines) do
      max_body_w = math.max(max_body_w, dwidth(bl) + #hpad * 2)
    end
    local inner_w = math.min(max_inner, math.max(24, label_w + 2, max_body_w))
    if block_opts.min_inner_w then
      inner_w = math.min(max_inner, math.max(inner_w, block_opts.min_inner_w))
    end
    local tail_len = math.max(1, inner_w + 1 - label_w)
    local top_row = add_line('╭─' .. label .. string.rep('─', tail_len) .. '╮', start_src, pfx .. 'CodeBorder')
    if label ~= '' then
      local ls = #pad + #'╭─'
      add_hl(top_row, ls, ls + #label, pfx .. 'CodeLang')
    end
    local body_prefix = '│ '
    local body_suffix = ' │'
    local first_body_row = #lines
    local row_map = {} -- 1-based source line index -> { row = out_row, max_bytes = #chunk } (only when unwrapped)
    for idx, bl in ipairs(body_lines) do
      local mapped = math.min(end_src, start_src + idx)
      local eff_bl = is_math and bl ~= '' and (hpad .. bl .. hpad) or bl
      local chunks = dwidth(eff_bl) > inner_w and wrap_text(eff_bl, inner_w) or { eff_bl }
      for cidx, chunk in ipairs(chunks) do
        local gap = math.max(0, inner_w - dwidth(chunk))
        local padded = chunk .. string.rep(' ', gap)
        local crow = add_line(body_prefix .. padded .. body_suffix, mapped)
        local left_end = #pad + #'│'
        local content_start = #pad + #body_prefix
        local content_end = content_start + #chunk
        local right_start = #pad + #body_prefix + #padded + 1
        add_hl(crow, #pad, left_end, pfx .. 'CodeBorder')
        if is_math and #chunk > 0 then
          for _, sp in ipairs(Math.highlight_line(chunk, content_start, pfx)) do
            add_hl(crow, sp.s, sp.e, sp.hl)
          end
        elseif body_hl and #chunk > 0 then
          add_hl(crow, content_start, content_end, body_hl)
        end
        add_hl(crow, right_start, right_start + #'│', pfx .. 'CodeBorder')
        if #chunks == 1 and cidx == 1 then
          row_map[idx] = { row = crow, max_bytes = #chunk }
        end
      end
    end
    local last_body_row = #lines - 1
    add_line('╰' .. string.rep('─', inner_w + 2) .. '╯', end_src, pfx .. 'CodeBorder')

    if block_opts.raw_math and block_opts.raw_math ~= '' then
      table.insert(math_blocks, {
        kind = 'math',
        expr = block_opts.raw_math,
        start_row = first_body_row, -- 0-based buffer row
        end_row = last_body_row,
        col_byte = #pad + #body_prefix + 2, -- 1-based byte offset inside `│  ` for screenpos()
        max_cols = math.max(12, inner_w - 2),
        rows = math.max(1, last_body_row - first_body_row + 1),
      })
    elseif block_opts.image_src and block_opts.image_src ~= '' then
      table.insert(math_blocks, {
        kind = 'file',
        src = block_opts.image_src,
        base_dir = opts.base_dir,
        size_spec = block_opts.size_spec,
        start_row = first_body_row,
        end_row = last_body_row,
        col_byte = #pad + #body_prefix + 2,
        max_cols = math.max(12, avail_w - 6),
        max_rows = opts.max_image_rows,
        rows = math.max(1, last_body_row - first_body_row + 1),
      })
    end

    if lang_for_ts and lang_for_ts ~= '' and #body_lines > 0 then
      table.insert(code_blocks, {
        lang = lang_for_ts,
        lines = body_lines,
        row_map = row_map,
        col_offset = #pad + #body_prefix,
      })
    end
  end

  local bullets = { '•', '◦', '▪' }
  local i, n = 1, #raw_lines
  while i <= n do
    local line = raw_lines[i]
    local trimmed = vim.trim(line)
    local fence_char, fence_rest = line:match('^%s*([`~][`~][`~]+)(.*)$')
    if fence_char then
      local start_src = i
      local lang = vim.trim(fence_rest or ''):match('^([^%s]+)') or ''
      local raw_code = {}
      i = i + 1
      while i <= n do
        local cl = raw_lines[i]
        if cl:match('^%s*' .. fence_char:sub(1, 1):rep(3) .. '+%s*$') and #(cl:match('^%s*([`~]+)') or '') >= #fence_char then
          i = i + 1
          break
        end
        table.insert(raw_code, cl)
        i = i + 1
      end
      local end_src = math.min(n, i - 1)
      local ext_lines = nil
      if opts.ext_render and lang ~= '' and #raw_code > 0 then
        ext_lines = opts.ext_render(lang, table.concat(raw_code, '\n'), avail_w - 4)
      end
      if ext_lines then
        emit_framed_block(lang .. ' (rendered)', ext_lines, start_src, end_src, pfx .. 'CodeBlock', nil)
      elseif (lang == 'math' or lang == 'latex') and #raw_code > 0 then
        local raw_math = table.concat(raw_code, '\n')
        local img_info = opts.math_image and opts.math_image(raw_math, avail_w - 6) or nil
        if img_info then
          local blanks = {}
          for _ = 1, img_info.rows do table.insert(blanks, '') end
          emit_framed_block(lang, blanks, start_src, end_src, nil, nil, {
            is_math = true,
            raw_math = raw_math,
            min_inner_w = img_info.cols + 2,
          })
        else
          emit_framed_block(lang, Math.render_block(raw_math, { style = opts.math_style }), start_src, end_src, pfx .. 'Math', nil, {
            is_math = true,
            raw_math = raw_math,
          })
        end
      else
        emit_framed_block(lang, raw_code, start_src, end_src, pfx .. 'CodeBlock', lang)
      end
    elseif trimmed:match('^%$%$(.*)%$%$$') and #trimmed > 4 then
      -- Single-line display math: $$ ... $$
      local expr = vim.trim(trimmed:match('^%$%$(.*)%$%$$'))
      local img_info = opts.math_image and opts.math_image(expr, avail_w - 6) or nil
      local ext_lines = (not img_info) and opts.ext_render and opts.ext_render('math', expr, avail_w - 4) or nil
      if img_info then
        local blanks = {}
        for _ = 1, img_info.rows do table.insert(blanks, '') end
        emit_framed_block('math', blanks, i, i, nil, nil, {
          is_math = true,
          raw_math = expr,
          min_inner_w = img_info.cols + 2,
        })
      elseif ext_lines then
        emit_framed_block('math', ext_lines, i, i, pfx .. 'Math', nil, { is_math = true, raw_math = expr })
      else
        emit_framed_block('math', Math.render_block(expr, { style = opts.math_style }), i, i, pfx .. 'Math', nil, { is_math = true, raw_math = expr })
      end
      i = i + 1
    elseif trimmed == '$$' then
      -- Multi-line display math block
      local start_src = i
      local math_lines = {}
      i = i + 1
      while i <= n do
        if vim.trim(raw_lines[i]) == '$$' then
          i = i + 1
          break
        end
        table.insert(math_lines, raw_lines[i])
        i = i + 1
      end
      local end_src = math.min(n, i - 1)
      local raw_math = table.concat(math_lines, '\n')
      local img_info = opts.math_image and #math_lines > 0 and opts.math_image(raw_math, avail_w - 6) or nil
      local ext_lines = (not img_info) and opts.ext_render and #math_lines > 0 and opts.ext_render('math', raw_math, avail_w - 4) or nil
      if img_info then
        local blanks = {}
        for _ = 1, img_info.rows do table.insert(blanks, '') end
        emit_framed_block('math', blanks, start_src, end_src, nil, nil, {
          is_math = true,
          raw_math = raw_math,
          min_inner_w = img_info.cols + 2,
        })
      elseif ext_lines then
        emit_framed_block('math', ext_lines, start_src, end_src, pfx .. 'Math', nil, { is_math = true, raw_math = raw_math })
      else
        emit_framed_block('math', Math.render_block(raw_math, { style = opts.math_style }), start_src, end_src, pfx .. 'Math', nil, { is_math = true, raw_math = raw_math })
      end
    elseif i < n and line:find('|', 1, true) and parse_table_sep(raw_lines[i + 1]) then
      local hcells = split_table_row(line)
      local aligns = parse_table_sep(raw_lines[i + 1])
      if hcells and aligns then
        local start_src = i
        i = i + 2
        local brows = {}
        while i <= n do
          local rline = raw_lines[i]
          if vim.trim(rline) == '' or not rline:find('|', 1, true) then
            break
          end
          local rcells = split_table_row(rline)
          if not rcells then
            break
          end
          table.insert(brows, rcells)
          i = i + 1
        end
        render_table(hcells, aligns, brows, start_src, i - 1)
      else
        emit_inline('', line, i)
        i = i + 1
      end
    elseif line:match('^%s*(#+)%s+(.+)$') then
      local hashes, title_raw = line:match('^%s*(#+)%s+(.+)$')
      local level = math.min(6, #hashes)
      local title = parse_inline(vim.trim((title_raw:gsub('%s+#+%s*$', ''))), pfx)
      local h_hl = pfx .. 'H' .. math.min(4, level)
      local prev_lnum = #lines + 1
      table.insert(headings, {
        level = level,
        text = title,
        src_line = i,
        prev_line = prev_lnum,
      })
      if level == 1 then
        add_line('▌ ' .. title, i, h_hl)
        add_line(string.rep('═', math.min(avail_w, math.max(12, dwidth(title) + 2))), i, pfx .. 'Rule')
      elseif level == 2 then
        add_line('▎ ' .. title, i, h_hl)
        add_line(string.rep('─', math.min(avail_w, math.max(10, dwidth(title) + 2))), i, pfx .. 'Rule')
      elseif level == 3 then
        add_line('▸ ' .. title, i, h_hl)
      else
        add_line(string.rep(' ', math.max(0, level - 4)) .. '• ' .. title, i, h_hl)
      end
      i = i + 1
    elseif trimmed:match('^%-%-%-+$') or trimmed:match('^%*%*%*+$') or trimmed:match('^___+$') then
      add_line(string.rep('─', math.min(avail_w, 64)), i, pfx .. 'Rule')
      i = i + 1
    elseif line:match('^%s*>') then
      local alert_kind = line:match('^%s*>%s*%[!([A-Z]+)%]%s*$')
      if alert_kind and ALERTS[alert_kind] then
        local a = ALERTS[alert_kind]
        local head_row = add_line('┃ ' .. a.icon .. a.label, i, pfx .. a.hl)
        add_hl(head_row, #pad, #pad + #'┃', pfx .. a.hl)
        i = i + 1
        while i <= n and raw_lines[i]:match('^%s*>') do
          emit_inline('┃ ', raw_lines[i]:gsub('^%s*>%s?', '', 1), i, pfx .. a.hl)
          i = i + 1
        end
      else
        emit_inline('┃ ', line:gsub('^%s*>%s?', '', 1), i, pfx .. 'QuoteBar', pfx .. 'Quote')
        i = i + 1
      end
    elseif line:match('^(%s*)[-%*+]%s+%[([ xX])%]%s+(.*)$') then
      local sp, mark, body = line:match('^(%s*)[-%*+]%s+%[([ xX])%]%s+(.*)$')
      local done = mark:lower() == 'x'
      emit_inline(sp .. (done and '☑ ' or '☐ '), body, i, done and (pfx .. 'CheckDone') or (pfx .. 'CheckTodo'), done and (pfx .. 'Strike') or nil)
      i = i + 1
    elseif line:match('^(%s*)[-%*+]%s+(.*)$') then
      local sp, body = line:match('^(%s*)[-%*+]%s+(.*)$')
      local depth = math.min(#bullets, math.floor(#sp / 2) + 1)
      emit_inline(sp .. bullets[depth] .. ' ', body, i, pfx .. 'Bullet')
      i = i + 1
    elseif line:match('^(%s*)(%d+[%.%)])%s+(.*)$') then
      local sp, num, body = line:match('^(%s*)(%d+[%.%)])%s+(.*)$')
      emit_inline(sp .. num .. ' ', body, i, pfx .. 'Bullet')
      i = i + 1
    elseif line:match('^%s*!%[([^%]]*)%]%(([^%)]+)%)%s*$')
      or line:match('^%s*!%[([^%]]*)%]%(([^%)]+)%)%s*(%b{})%s*$') then
      local alt_raw, src_raw, attr_raw = line:match('^%s*!%[([^%]]*)%]%(([^%)]+)%)%s*(%b{})%s*$')
      if not src_raw then
        alt_raw, src_raw = line:match('^%s*!%[([^%]]*)%]%(([^%)]+)%)%s*$')
      end
      local size_spec = {}
      local alt = alt_raw or ''
      local img_src = src_raw or ''

      local function apply_dim(key, val)
        if not val or val == '' then
          return
        end
        local pct = val:match('^(%d+%.?%d*)%%$')
        if pct then
          size_spec[key .. '_pct'] = tonumber(pct)
          return
        end
        local px = val:match('^(%d+%.?%d*)p?x?$')
        if px then
          size_spec[key] = tonumber(px)
        end
      end

      -- 1) Obsidian style: ![caption|300](img.png), ![caption|300x200](img.png), ![caption|50%](img.png)
      local cap_part, pipe_sz = alt:match('^(.-)%s*|%s*([%d%.%%xX]+)%s*$')
      if pipe_sz then
        alt = cap_part
        local pw, ph = pipe_sz:match('^(%d+%.?%d*)[xX](%d+%.?%d*)$')
        if pw and ph then
          apply_dim('width', pw)
          apply_dim('height', ph)
        else
          apply_dim('width', pipe_sz)
        end
      end

      -- 2) GFM / VS Code style: ![cap](img.png =300x200), =300x, =x200, =50%
      local url_part, eq_sz = img_src:match('^(.-)%s+=([%d%.%%xX]+)%s*$')
      if eq_sz then
        img_src = vim.trim(url_part)
        local ew, eh = eq_sz:match('^(%d*%.?%d*)[xX](%d*%.?%d*)$')
        if ew ~= nil then
          if ew ~= '' then apply_dim('width', ew) end
          if eh ~= '' then apply_dim('height', eh) end
        else
          apply_dim('width', eq_sz)
        end
      end

      -- 3) Pandoc / Marp attribute style: ![cap](img.png){width=50% height=200px}
      if attr_raw then
        local aw = attr_raw:match('width%s*=%s*["\']?([%d%.%%pPxX]+)["\']?')
        local ah = attr_raw:match('height%s*=%s*["\']?([%d%.%%pPxX]+)["\']?')
        if aw then apply_dim('width', aw:lower()) end
        if ah then apply_dim('height', ah:lower()) end
      end

      local has_size = next(size_spec) ~= nil
      local img_info = opts.local_image and opts.local_image(img_src, avail_w - 6, has_size and size_spec or nil) or nil
      if img_info then
        local blanks = {}
        for _ = 1, img_info.rows do table.insert(blanks, '') end
        local caption = vim.trim(alt)
        if caption == '' then
          caption = img_info.name or 'image'
        end
        emit_framed_block('🖼 ' .. caption, blanks, i, i, nil, nil, {
          image_src = img_src,
          size_spec = has_size and size_spec or nil,
          min_inner_w = img_info.cols + 2,
        })
      else
        emit_inline('', string.format('![%s](%s)', vim.trim(alt), img_src), i)
      end
      i = i + 1
    elseif trimmed:match('^<img%s+.-/?>%s*$') then
      local img_src = trimmed:match('src%s*=%s*"([^"]+)"') or trimmed:match("src%s*=%s*'([^']+)'")
      local alt = trimmed:match('alt%s*=%s*"([^"]*)"') or trimmed:match("alt%s*=%s*'([^']*)'") or ''
      local size_spec = {}
      local function parse_html_dim(key, raw_v)
        if not raw_v then return end
        raw_v = vim.trim(raw_v):lower()
        local pct = raw_v:match('^(%d+%.?%d*)%%$')
        if pct then
          size_spec[key .. '_pct'] = tonumber(pct)
        else
          local px = raw_v:match('^(%d+%.?%d*)p?x?$')
          if px then size_spec[key] = tonumber(px) end
        end
      end
      local hw = trimmed:match('width%s*=%s*"([^"]+)"') or trimmed:match("width%s*=%s*'([^']+)'") or trimmed:match('width%s*=%s*([%d%.%%pPxX]+)')
      local hh = trimmed:match('height%s*=%s*"([^"]+)"') or trimmed:match("height%s*=%s*'([^']+)'") or trimmed:match('height%s*=%s*([%d%.%%pPxX]+)')
      local style_attr = trimmed:match('style%s*=%s*"([^"]+)"') or trimmed:match("style%s*=%s*'([^']+)'")
      if style_attr then
        hw = hw or style_attr:match('width%s*:%s*([%d%.%%pPxX]+)')
        hh = hh or style_attr:match('height%s*:%s*([%d%.%%pPxX]+)')
      end
      parse_html_dim('width', hw)
      parse_html_dim('height', hh)

      local has_size = next(size_spec) ~= nil
      local img_info = img_src and opts.local_image and opts.local_image(img_src, avail_w - 6, has_size and size_spec or nil) or nil
      if img_info then
        local blanks = {}
        for _ = 1, img_info.rows do table.insert(blanks, '') end
        local caption = vim.trim(alt) ~= '' and vim.trim(alt) or (img_info.name or 'image')
        emit_framed_block('🖼 ' .. caption, blanks, i, i, nil, nil, {
          image_src = img_src,
          size_spec = has_size and size_spec or nil,
          min_inner_w = img_info.cols + 2,
        })
      elseif img_src then
        emit_inline('', string.format('![%s](%s)', alt, img_src), i)
      else
        emit_inline('', line, i)
      end
      i = i + 1
    else
      if trimmed == '' then
        add_line('', i)
      else
        emit_inline('', line, i)
      end
      i = i + 1
    end
  end

  return {
    lines = lines,
    hls = hls,
    source_map = source_map,
    headings = headings,
    code_blocks = code_blocks,
    math_blocks = math_blocks,
    media_blocks = math_blocks,
  }
end

return M
