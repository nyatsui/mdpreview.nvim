--- mdpreview.nvim: Live side-by-side terminal Markdown preview for Neovim.
--- Pure Lua, zero required dependencies, works seamlessly over SSH/tmux.
local Highlight = require('mdpreview.highlight')
local Render = require('mdpreview.render')
local Ext = require('mdpreview.ext')
local Image = require('mdpreview.image')

local M = {}

local NS = vim.api.nvim_create_namespace('mdpreview')
local NS_TS = vim.api.nvim_create_namespace('mdpreview_ts')
local sessions = {} -- src_buf -> session table

local defaults = {
  split = 'right',            -- 'right' | 'left' | 'below'
  width = nil,                -- nil (50% split), float (0..1 ratio), or integer columns
  page_width = nil,           -- optional max reading width (e.g. 90); centers content when pane is wider
  debounce_ms = 50,           -- live update debounce while typing
  sync_scroll = true,         -- keep preview scrolled with raw cursor
  treesitter_code = true,     -- apply Tree-sitter highlights inside fenced code blocks if parser is installed
  auto_detect_renderers = true, -- auto-use optional CLIs (termaid for mermaid, utftex for math/latex) if in PATH
  code_renderers = {},        -- custom lang -> cmd[] (e.g. { mermaid = { 'termaid' }, math = { 'utftex' } })
  images = true,              -- render local Markdown images ![alt](path) inline on supported terminals
  image_max_rows = nil,       -- nil = auto-fit preview window height, 0..1 = window ratio, or integer rows
  math_images = true,         -- render display math as inline terminal images when terminal & matplotlib support it
  math_style = 'compact',     -- text fallback style: 'compact' (1-line ∑ⁿₖ₌₁) | 'stacked' (3-line limits)
  table_row_separator = false, -- false | true | 'auto' (thin ├─┼─┤ between data rows; header always uses heavy ┝━┿━┥)
  image_protocol = 'auto',    -- 'auto' | 'iterm2' | 'kitty' | 'none'
  math_image_dpi = 200,
  math_image_fontsize = 18,
  math_image_fg = nil,        -- nil = auto match Normal highlight fg
  preview_keymaps = {
    close = 'q',
    jump_source = '<CR>',
    toc = 't',
    toc_alt = 'gO',
    refresh = 'r',
    toggle_images = 'i',
    toggle_math_images = 'm',
    toggle_table_borders = 'b',
    next_heading = ']]',
    prev_heading = '[[',
  },
}

M.config = vim.deepcopy(defaults)

local LANG_ALIAS = {
  sh = 'bash',
  shell = 'bash',
  zsh = 'bash',
  py = 'python',
  js = 'javascript',
  ts = 'typescript',
  yml = 'yaml',
  md = 'markdown',
  rs = 'rust',
  rb = 'ruby',
  ['c++'] = 'cpp',
}

local function apply_treesitter_code(prev_buf, rendered_lines, code_blocks)
  vim.api.nvim_buf_clear_namespace(prev_buf, NS_TS, 0, -1)
  if not M.config.treesitter_code or not code_blocks or #code_blocks == 0 then
    return
  end
  if not (vim.treesitter and vim.treesitter.get_string_parser and vim.treesitter.query and vim.treesitter.query.get) then
    return
  end
  for _, block in ipairs(code_blocks) do
    local raw_lang = (block.lang or ''):lower()
    local lang = LANG_ALIAS[raw_lang] or raw_lang
    local ok_lang, resolved = pcall(vim.treesitter.language.get_lang, lang)
    local ts_lang = (ok_lang and resolved and resolved ~= '') and resolved or lang
    if ts_lang ~= '' then
      pcall(function()
        local code = table.concat(block.lines, '\n')
        local parser = vim.treesitter.get_string_parser(code, ts_lang)
        if not parser then
          return
        end
        local query = vim.treesitter.query.get(ts_lang, 'highlights')
        if not query then
          return
        end
        local trees = parser:parse()
        if not trees or not trees[1] then
          return
        end
        local root = trees[1]:root()
        for id, node in query:iter_captures(root, code, 0, #block.lines) do
          local cap = query.captures[id]
          if cap and not vim.startswith(cap, '_') then
            local sr, sc, er, ec = node:range()
            local hl_group = '@' .. cap .. '.' .. ts_lang
            for r = sr, math.min(er, #block.lines - 1) do
              local mapped = block.row_map and block.row_map[r + 1]
              if mapped then
                local out_row = mapped.row
                local max_col = block.col_offset + mapped.max_bytes
                local line_start = block.col_offset + (r == sr and sc or 0)
                local line_end = (r == er) and (block.col_offset + ec) or max_col
                line_start = math.max(block.col_offset, math.min(line_start, max_col))
                line_end = math.max(line_start, math.min(line_end, max_col))
                if line_end > line_start then
                  pcall(vim.api.nvim_buf_set_extmark, prev_buf, NS_TS, out_row, line_start, {
                    end_col = line_end,
                    hl_group = hl_group,
                    priority = 210,
                  })
                end
              end
            end
          end
        end
      end)
    end
  end
end

local function find_session(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if sessions[buf] then
    return sessions[buf]
  end
  for _, s in pairs(sessions) do
    if s.prev_buf == buf then
      return s
    end
  end
  return nil
end

local function close_session(src_buf)
  local s = sessions[src_buf]
  if not s then
    return
  end
  sessions[src_buf] = nil
  if s.timer then
    pcall(function()
      if not s.timer:is_closing() then
        s.timer:stop()
        s.timer:close()
      end
    end)
  end
  if s.img_timer then
    pcall(function()
      if not s.img_timer:is_closing() then
        s.img_timer:stop()
        s.img_timer:close()
      end
    end)
  end
  Image.clear(s.img_state)
  if s.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, s.augroup)
  end
  if s.prev_win and vim.api.nvim_win_is_valid(s.prev_win) then
    pcall(vim.api.nvim_win_close, s.prev_win, true)
  end
  if s.prev_buf and vim.api.nvim_buf_is_valid(s.prev_buf) then
    pcall(vim.api.nvim_buf_delete, s.prev_buf, { force = true })
  end
end

local function sync_scroll(s)
  if not M.config.sync_scroll then
    return false
  end
  if not (s and vim.api.nvim_win_is_valid(s.src_win) and vim.api.nvim_win_is_valid(s.prev_win) and s.source_map and #s.source_map > 0) then
    return false
  end
  local max_line = vim.api.nvim_buf_line_count(s.prev_buf)
  local win_h = vim.api.nvim_win_get_height(s.prev_win)
  local has_winbar = (vim.wo[s.prev_win].winbar or '') ~= ''
  local eff_h = math.max(1, win_h - (has_winbar and 1 or 0))
  -- If the entire preview fits inside the window, never scroll/redraw prev_win on left cursor moves
  -- (keeps iTerm2 inline images rock-solid with zero flicker).
  if max_line <= eff_h then
    return false
  end

  local src_line = vim.api.nvim_win_get_cursor(s.src_win)[1]
  local target = 1
  for out_lnum, mapped_src in ipairs(s.source_map) do
    if mapped_src <= src_line then
      target = out_lnum
    else
      break
    end
  end
  target = math.max(1, math.min(target, max_line))

  local prev_top = vim.api.nvim_win_call(s.prev_win, function()
    return vim.fn.line('w0')
  end)
  local prev_bot = vim.api.nvim_win_call(s.prev_win, function()
    return vim.fn.line('w$')
  end)
  -- Skip redundant zz when target is already comfortably inside the visible viewport
  local margin = math.min(3, math.floor(eff_h / 4))
  if target >= prev_top + margin and target <= prev_bot - margin then
    return false
  end

  pcall(vim.api.nvim_win_set_cursor, s.prev_win, { target, 0 })
  pcall(vim.api.nvim_win_call, s.prev_win, function()
    vim.cmd('normal! zz')
  end)
  local new_top = vim.api.nvim_win_call(s.prev_win, function()
    return vim.fn.line('w0')
  end)
  return new_top ~= prev_top
end

local schedule_refresh
local schedule_place_images

schedule_place_images = function(s, delay_ms, force)
  if not (s and s.img_timer) then
    return
  end
  if force then
    s.img_force = true
  end
  pcall(function()
    if not s.img_timer:is_closing() then
      s.img_timer:stop()
      s.img_timer:start(delay_ms or 25, 0, vim.schedule_wrap(function()
        if sessions[s.src_buf] == s and vim.api.nvim_win_is_valid(s.prev_win) then
          local f = s.img_force == true
          s.img_force = false
          Image.place_all(s.prev_win, s.math_blocks, s.opts, s.img_state, f, function()
            if sessions[s.src_buf] == s then
              schedule_place_images(s, 15, true)
            end
          end)
        end
      end))
    end
  end)
end

local function refresh_session(s)
  if not (s and vim.api.nvim_buf_is_valid(s.src_buf) and vim.api.nvim_buf_is_valid(s.prev_buf) and vim.api.nvim_win_is_valid(s.prev_win)) then
    if s then
      close_session(s.src_buf)
    end
    return
  end
  local w = math.max(32, vim.api.nvim_win_get_width(s.prev_win))
  local h = math.max(8, vim.api.nvim_win_get_height(s.prev_win))
  local has_winbar = (vim.wo[s.prev_win].winbar or '') ~= ''
  local win_max_rows = math.max(4, h - (has_winbar and 1 or 0) - 3)
  local raw = vim.api.nvim_buf_get_lines(s.src_buf, 0, -1, false)
  local buf_name = vim.api.nvim_buf_get_name(s.src_buf)
  local base_dir = (buf_name ~= '' and vim.fn.fnamemodify(buf_name, ':p:h')) or vim.fn.getcwd()
  local rendered = Render.render_lines(raw, w, {
    page_width = s.opts.page_width,
    base_dir = base_dir,
    max_image_rows = win_max_rows,
    math_style = s.opts.math_style,
    table_row_separator = s.opts.table_row_separator,
    math_image = function(expr, max_cols)
      return Image.get_or_request(expr, max_cols, s.opts, function()
        if sessions[s.src_buf] == s then
          schedule_refresh(s, 15)
        end
      end)
    end,
    local_image = function(src, max_cols, size_spec)
      return Image.get_local_image(src, base_dir, max_cols, s.opts, function()
        if sessions[s.src_buf] == s then
          schedule_refresh(s, 15)
        end
      end, size_spec, win_max_rows)
    end,
    ext_render = function(lang, code, avail_w)
      return Ext.get_or_request(lang, code, avail_w, s.opts, function()
        if sessions[s.src_buf] == s then
          schedule_refresh(s, 10)
        end
      end)
    end,
  })
  s.source_map = rendered.source_map
  s.headings = rendered.headings
  s.math_blocks = rendered.media_blocks
  s.width = w
  s.height = h

  vim.bo[s.prev_buf].modifiable = true
  vim.api.nvim_buf_set_lines(s.prev_buf, 0, -1, false, rendered.lines)
  vim.bo[s.prev_buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(s.prev_buf, NS, 0, -1)
  for _, h in ipairs(rendered.hls) do
    local row = h[1]
    local line = rendered.lines[row + 1] or ''
    local e = h[3] == -1 and #line or math.min(h[3], #line)
    if e > h[2] then
      pcall(vim.api.nvim_buf_set_extmark, s.prev_buf, NS, row, h[2], {
        end_col = e,
        hl_group = h[4],
        priority = 200,
      })
    end
  end

  apply_treesitter_code(s.prev_buf, rendered.lines, rendered.code_blocks)
  if vim.api.nvim_get_current_win() == s.src_win then
    sync_scroll(s)
  end
  if s.math_blocks and #s.math_blocks > 0 and Image.can_place(s.opts) then
    schedule_place_images(s, 25, true)
  else
    Image.clear(s.img_state, false)
  end
end

schedule_refresh = function(s, delay_ms)
  if not s or not s.timer then
    return
  end
  pcall(function()
    if not s.timer:is_closing() then
      s.timer:stop()
      s.timer:start(delay_ms or M.config.debounce_ms or 50, 0, vim.schedule_wrap(function()
        refresh_session(s)
      end))
    end
  end)
end

local function jump_to_heading(s, heading)
  if not heading then
    return
  end
  if s and vim.api.nvim_win_is_valid(s.src_win) and vim.api.nvim_buf_is_valid(s.src_buf) then
    local max_src = vim.api.nvim_buf_line_count(s.src_buf)
    local sl = math.max(1, math.min(heading.src_line, max_src))
    pcall(vim.api.nvim_win_set_cursor, s.src_win, { sl, 0 })
    pcall(vim.api.nvim_win_call, s.src_win, function()
      vim.cmd('normal! zz')
    end)
  end
  if s and vim.api.nvim_win_is_valid(s.prev_win) and vim.api.nvim_buf_is_valid(s.prev_buf) then
    local max_prev = vim.api.nvim_buf_line_count(s.prev_buf)
    local pl = math.max(1, math.min(heading.prev_line, max_prev))
    pcall(vim.api.nvim_win_set_cursor, s.prev_win, { pl, 0 })
    pcall(vim.api.nvim_win_call, s.prev_win, function()
      vim.cmd('normal! zz')
    end)
  end
end

--- Jump from the current preview cursor line to the corresponding line in the raw buffer.
function M.jump_to_source()
  local s = find_session()
  if not (s and vim.api.nvim_win_is_valid(s.src_win) and vim.api.nvim_win_is_valid(s.prev_win)) then
    return false
  end
  local prev_line = vim.api.nvim_win_get_cursor(s.prev_win)[1]
  local src_line = s.source_map and s.source_map[prev_line]
  if not src_line then
    return false
  end
  local max_src = vim.api.nvim_buf_line_count(s.src_buf)
  src_line = math.max(1, math.min(src_line, max_src))
  vim.api.nvim_set_current_win(s.src_win)
  pcall(vim.api.nvim_win_set_cursor, s.src_win, { src_line, 0 })
  pcall(vim.cmd, 'normal! zz')
  return true
end

local function move_heading(s, delta)
  if not (s and s.headings and #s.headings > 0 and vim.api.nvim_win_is_valid(s.prev_win)) then
    return
  end
  local cur = vim.api.nvim_win_get_cursor(s.prev_win)[1]
  local chosen
  if delta > 0 then
    for _, h in ipairs(s.headings) do
      if h.prev_line > cur then
        chosen = h
        break
      end
    end
    chosen = chosen or s.headings[1]
  else
    for idx = #s.headings, 1, -1 do
      if s.headings[idx].prev_line < cur then
        chosen = s.headings[idx]
        break
      end
    end
    chosen = chosen or s.headings[#s.headings]
  end
  jump_to_heading(s, chosen)
end

--- Open an interactive Table of Contents floating picker for the current document.
---@param src_buf? integer
function M.toc(src_buf)
  local s = find_session(src_buf)
  local target_buf = (s and s.src_buf) or src_buf or vim.api.nvim_get_current_buf()
  local target_win = (s and s.src_win) or vim.api.nvim_get_current_win()
  local headings = s and s.headings
  if not headings then
    local raw = vim.api.nvim_buf_get_lines(target_buf, 0, -1, false)
    headings = Render.render_lines(raw, 80).headings
  end
  if not headings or #headings == 0 then
    vim.notify('mdpreview: No headings found', vim.log.levels.INFO)
    return false
  end

  local toc_lines = {}
  local max_w = 24
  for _, h in ipairs(headings) do
    local indent = string.rep('  ', math.max(0, h.level - 1))
    local bullet = h.level == 1 and '▌ ' or (h.level == 2 and '▎ ' or '▸ ')
    local entry = string.format(' %s%s%s  (L%d)', indent, bullet, h.text, h.src_line)
    table.insert(toc_lines, entry)
    max_w = math.max(max_w, vim.fn.strdisplaywidth(entry) + 2)
  end

  local width = math.min(math.max(36, max_w), math.max(36, math.floor(vim.o.columns * 0.6)))
  local height = math.min(#toc_lines, math.max(4, math.floor(vim.o.lines * 0.6)))
  local row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - width) / 2))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, toc_lines)
  vim.bo[buf].modifiable = false

  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = row,
    col = col,
    style = 'minimal',
    border = 'rounded',
    title = ' Table of Contents (<CR> jump · q close) ',
    title_pos = 'center',
  })
  vim.wo[win].cursorline = true

  -- Pre-select closest heading to current cursor
  local cur_src = vim.api.nvim_win_is_valid(target_win) and vim.api.nvim_win_get_cursor(target_win)[1] or 1
  local sel = 1
  for idx, h in ipairs(headings) do
    if h.src_line <= cur_src then
      sel = idx
    else
      break
    end
  end
  pcall(vim.api.nvim_win_set_cursor, win, { sel, 0 })

  local function close_toc()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end

  vim.keymap.set('n', 'q', close_toc, { buffer = buf, nowait = true, silent = true })
  vim.keymap.set('n', '<Esc>', close_toc, { buffer = buf, nowait = true, silent = true })
  vim.keymap.set('n', '<CR>', function()
    local idx = vim.api.nvim_win_get_cursor(win)[1]
    local chosen = headings[idx]
    close_toc()
    if not chosen then
      return
    end
    if s then
      jump_to_heading(s, chosen)
      if vim.api.nvim_win_is_valid(s.src_win) then
        vim.api.nvim_set_current_win(s.src_win)
      end
    elseif vim.api.nvim_win_is_valid(target_win) then
      vim.api.nvim_set_current_win(target_win)
      pcall(vim.api.nvim_win_set_cursor, target_win, { chosen.src_line, 0 })
      pcall(vim.cmd, 'normal! zz')
    end
  end, { buffer = buf, nowait = true, silent = true })

  return true
end

--- Open a live side-by-side preview for the given (or current) buffer.
---@param src_buf? integer
---@param opts? table
function M.open(src_buf, opts)
  Highlight.setup()
  src_buf = src_buf or vim.api.nvim_get_current_buf()
  local cur_win = vim.api.nvim_get_current_win()
  local eff = vim.tbl_deep_extend('force', {}, M.config, opts or {})

  if sessions[src_buf] and vim.api.nvim_win_is_valid(sessions[src_buf].prev_win) then
    sessions[src_buf].opts = eff
    refresh_session(sessions[src_buf])
    return sessions[src_buf]
  end
  close_session(src_buf)

  local prev_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[prev_buf].bufhidden = 'wipe'
  vim.bo[prev_buf].buftype = 'nofile'
  vim.bo[prev_buf].swapfile = false
  vim.bo[prev_buf].filetype = 'mdpreview'

  if eff.split == 'left' then
    vim.cmd('topleft vsplit')
  elseif eff.split == 'below' then
    vim.cmd('botright split')
  else
    vim.cmd('botright vsplit')
  end

  local prev_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(prev_win, prev_buf)
  if eff.split ~= 'below' and eff.width then
    local cols = eff.width <= 1 and math.max(30, math.floor(vim.o.columns * eff.width)) or math.max(30, math.floor(eff.width))
    pcall(vim.api.nvim_win_set_width, prev_win, cols)
  end

  vim.wo[prev_win].number = false
  vim.wo[prev_win].relativenumber = false
  vim.wo[prev_win].signcolumn = 'no'
  vim.wo[prev_win].wrap = true
  vim.wo[prev_win].linebreak = true
  vim.wo[prev_win].breakindent = true
  vim.wo[prev_win].cursorline = false
  vim.wo[prev_win].cursorcolumn = false
  vim.wo[prev_win].colorcolumn = ''
  vim.wo[prev_win].list = false

  local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(src_buf), ':t')
  local title = (name ~= '' and name or 'Markdown') .. ' — Preview (live · t toc · b borders · i img · m math · <CR> jump · q close)'
  vim.wo[prev_win].winbar = '%#MdPreviewBar# ' .. title:gsub('%%', '%%%%') .. ' %#Normal#'

  -- Keep focus in the raw Markdown editor
  if vim.api.nvim_win_is_valid(cur_win) then
    vim.api.nvim_set_current_win(cur_win)
  end

  local aug = vim.api.nvim_create_augroup('mdpreview_' .. src_buf, { clear = true })
  local s = {
    src_buf = src_buf,
    src_win = cur_win,
    prev_buf = prev_buf,
    prev_win = prev_win,
    timer = vim.uv.new_timer(),
    img_timer = vim.uv.new_timer(),
    img_state = { kitty_ids = {}, has_iterm_images = false },
    augroup = aug,
    source_map = {},
    headings = {},
    math_blocks = {},
    opts = eff,
  }
  sessions[src_buf] = s

  local km = eff.preview_keymaps or {}
  local function pmap(lhs, fn, desc)
    if lhs and lhs ~= '' then
      vim.keymap.set('n', lhs, fn, { buffer = prev_buf, nowait = true, silent = true, desc = desc })
    end
  end
  pmap(km.close, function() close_session(src_buf) end, 'MdPreview: close')
  pmap(km.jump_source, function() M.jump_to_source() end, 'MdPreview: jump to source line')
  pmap(km.toc, function() M.toc(src_buf) end, 'MdPreview: Table of Contents')
  pmap(km.toc_alt, function() M.toc(src_buf) end, 'MdPreview: Table of Contents')
  pmap(km.refresh, function()
    Ext.clear_cache()
    Image.clear_cache()
    refresh_session(s)
  end, 'MdPreview: force refresh')
  pmap(km.toggle_images, function()
    M.toggle_images(src_buf)
  end, 'MdPreview: toggle inline local images')
  pmap(km.toggle_math_images, function()
    M.toggle_math_images(src_buf)
  end, 'MdPreview: toggle graphical/text math')
  pmap(km.toggle_table_borders, function()
    M.toggle_table_borders(src_buf)
  end, 'MdPreview: toggle table row borders')
  pmap(km.next_heading, function() move_heading(s, 1) end, 'MdPreview: next heading')
  pmap(km.prev_heading, function() move_heading(s, -1) end, 'MdPreview: previous heading')

  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'BufWritePost' }, {
    group = aug,
    buffer = src_buf,
    callback = function()
      schedule_refresh(s, eff.debounce_ms)
    end,
  })
  vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
    group = aug,
    buffer = src_buf,
    callback = function()
      if vim.api.nvim_get_current_win() == s.src_win then
        local scrolled = sync_scroll(s)
        if scrolled and s.math_blocks and #s.math_blocks > 0 and Image.can_place(s.opts) then
          schedule_place_images(s, 30, true)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd({ 'CursorMoved', 'WinEnter', 'WinLeave' }, {
    group = aug,
    buffer = prev_buf,
    callback = function()
      if s.math_blocks and #s.math_blocks > 0 and Image.can_place(s.opts) then
        schedule_place_images(s, 20, true)
      end
    end,
  })
  vim.api.nvim_create_autocmd('WinScrolled', {
    group = aug,
    callback = function(ev)
      if tonumber(ev.match) == s.prev_win and s.math_blocks and #s.math_blocks > 0 and Image.can_place(s.opts) then
        schedule_place_images(s, 30, true)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ 'VimResized', 'FocusGained' }, {
    group = aug,
    callback = function()
      if s.math_blocks and #s.math_blocks > 0 and Image.can_place(s.opts) then
        schedule_place_images(s, 40, true)
      end
    end,
  })
  vim.api.nvim_create_autocmd('WinResized', {
    group = aug,
    callback = function()
      if vim.api.nvim_win_is_valid(s.prev_win) then
        local w = math.max(32, vim.api.nvim_win_get_width(s.prev_win))
        local h = math.max(8, vim.api.nvim_win_get_height(s.prev_win))
        if w ~= s.width or h ~= s.height then
          schedule_refresh(s, 60)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufWipeout', {
    group = aug,
    buffer = src_buf,
    callback = function()
      close_session(src_buf)
    end,
  })
  vim.api.nvim_create_autocmd('WinClosed', {
    group = aug,
    callback = function(ev)
      local closed = tonumber(ev.match)
      if closed == s.prev_win or closed == s.src_win then
        vim.schedule(function()
          close_session(src_buf)
        end)
      end
    end,
  })

  refresh_session(s)
  return s
end

--- Close the preview associated with the given (or current) buffer.
---@param src_buf? integer
---@return boolean
function M.close(src_buf)
  local s = find_session(src_buf)
  if not s then
    return false
  end
  close_session(s.src_buf)
  return true
end

--- Toggle the live Markdown preview for the given (or current) buffer.
---@param src_buf? integer
---@param opts? table
---@return boolean
function M.toggle(src_buf, opts)
  if M.close(src_buf) then
    return false
  end
  M.open(src_buf, opts)
  return true
end

--- Toggle inline local images (`![alt](path)`) vs text fallback on the current preview.
---@param src_buf? integer
function M.toggle_images(src_buf)
  local s = find_session(src_buf)
  if not s then
    M.config.images = not (M.config.images ~= false)
    vim.notify('mdpreview: inline images ' .. (M.config.images and 'ON' or 'OFF'), vim.log.levels.INFO)
    return M.config.images
  end
  s.opts.images = not (s.opts.images ~= false)
  refresh_session(s)
  vim.notify('mdpreview: inline images ' .. (s.opts.images and 'ON' or 'OFF'), vim.log.levels.INFO)
  return s.opts.images
end

--- Toggle graphical math images vs pure-text 2D Unicode math on the current preview.
---@param src_buf? integer
function M.toggle_math_images(src_buf)
  local s = find_session(src_buf)
  if not s then
    M.config.math_images = not M.config.math_images
    vim.notify('mdpreview: math_images = ' .. tostring(M.config.math_images), vim.log.levels.INFO)
    return M.config.math_images
  end
  s.opts.math_images = not s.opts.math_images
  refresh_session(s)
  vim.notify('mdpreview: math images ' .. (s.opts.math_images and 'enabled (auto)' or 'disabled (2D text)'), vim.log.levels.INFO)
  return s.opts.math_images
end

--- Toggle horizontal separator lines between table data rows on the current preview.
---@param src_buf? integer
function M.toggle_table_borders(src_buf)
  local s = find_session(src_buf)
  if not s then
    M.config.table_row_separator = not (M.config.table_row_separator == true)
    vim.notify('mdpreview: table row borders ' .. (M.config.table_row_separator and 'ON' or 'OFF'), vim.log.levels.INFO)
    return M.config.table_row_separator
  end
  s.opts.table_row_separator = not (s.opts.table_row_separator == true)
  refresh_session(s)
  vim.notify('mdpreview: table row borders ' .. (s.opts.table_row_separator and 'ON' or 'OFF'), vim.log.levels.INFO)
  return s.opts.table_row_separator
end

--- Force refresh the preview (clearing external renderer & image caches).
---@param src_buf? integer
function M.refresh(src_buf)
  local s = find_session(src_buf)
  if not s then
    return false
  end
  Ext.clear_cache()
  Image.clear_cache()
  refresh_session(s)
  return true
end

--- Expose pure-Lua renderer for direct use/testing.
M.render_lines = Render.render_lines

--- Setup mdpreview.nvim configuration and highlight autocmd.
---@param opts? table
function M.setup(opts)
  M.config = vim.tbl_deep_extend('force', {}, defaults, opts or {})
  Highlight.setup()
  vim.api.nvim_create_autocmd('ColorScheme', {
    group = vim.api.nvim_create_augroup('mdpreview_hl', { clear = true }),
    callback = Highlight.setup,
  })
end

return M
