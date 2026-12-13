--- Hybrid terminal image renderer for display LaTeX math blocks.
--- Supports:
---   - iTerm2 Inline Image Protocol (OSC 1337)
---   - Kitty Graphics Protocol (Kitty, Ghostty, WezTerm)
---   - Automatic tmux DCS passthrough wrapping when $TMUX is set
---   - Graceful zero-error fallback to pure-Lua 2D Unicode math on unsupported terminals
---     (e.g. Windows PuTTY/KiTTY over SSH, Alacritty, Terminal.app) or when matplotlib is absent.
local M = {}

local cache = {} -- key -> { status = 'pending'|'ok'|'err', path, w, h }
local next_kitty_id = 41000
local backend_state = { checked = false, ok = false, python = nil, checking = false }

local function plugin_root()
  local src = debug.getinfo(1, 'S').source:sub(2)
  return vim.fn.fnamemodify(src, ':h:h:h')
end

local function script_path()
  return plugin_root() .. '/scripts/render_math.py'
end

local function cache_dir()
  return vim.fn.stdpath('cache') .. '/mdpreview/math'
end

local function mpl_config_dir()
  return vim.fn.stdpath('cache') .. '/mdpreview/mpl'
end

--- Detect which terminal graphics protocol is available.
---@param opts? table
---@return 'iterm2'|'kitty'|'none'
function M.detect_protocol(opts)
  opts = opts or {}
  if opts.image_protocol == 'none' then
    return 'none'
  end
  if opts.image_protocol == 'iterm2' or opts.image_protocol == 'kitty' then
    return opts.image_protocol
  end
  -- Headless or dumb terminal -> never emit image escape sequences
  if #vim.api.nvim_list_uis() == 0 then
    return 'none'
  end
  local term_prog = (vim.env.TERM_PROGRAM or ''):lower()
  local lc_term = (vim.env.LC_TERMINAL or ''):lower()
  local term = (vim.env.TERM or ''):lower()

  if vim.env.KITTY_WINDOW_ID and vim.env.KITTY_WINDOW_ID ~= '' then
    return 'kitty'
  end
  if term_prog == 'ghostty' or term:find('kitty', 1, true) then
    return 'kitty'
  end
  -- WezTerm supports OSC 1337 (iTerm2 protocol) natively without Kitty C=1 cursor-desync issues.
  if term_prog == 'iterm.app' or term_prog == 'wezterm' or lc_term == 'iterm2'
    or (vim.env.ITERM_SESSION_ID and vim.env.ITERM_SESSION_ID ~= '')
    or (vim.env.WEZTERM_PANE and vim.env.WEZTERM_PANE ~= '') then
    return 'iterm2'
  end
  return 'none'
end

local function resolve_python(opts)
  if opts and opts.python_cmd and vim.fn.executable(opts.python_cmd) == 1 then
    return opts.python_cmd
  end
  if type(vim.g.python3_host_prog) == 'string' and vim.g.python3_host_prog ~= '' and vim.fn.executable(vim.g.python3_host_prog) == 1 then
    return vim.g.python3_host_prog
  end
  if vim.fn.executable('python3') == 1 then
    return 'python3'
  end
  return nil
end

--- Asynchronously probe whether matplotlib is installed in Python.
---@param opts? table
---@param on_checked? fun(ok:boolean)
function M.probe_backend(opts, on_checked)
  if backend_state.checked then
    if on_checked then
      on_checked(backend_state.ok)
    end
    return backend_state.ok
  end
  if backend_state.checking then
    return false
  end
  local py = resolve_python(opts)
  if not py or vim.fn.filereadable(script_path()) ~= 1 then
    backend_state.checked = true
    backend_state.ok = false
    return false
  end
  backend_state.checking = true
  backend_state.python = py
  vim.fn.mkdir(mpl_config_dir(), 'p')
  local ok = pcall(vim.system, { py, '-c', 'import matplotlib' }, {
    timeout = 5000,
    env = { MPLCONFIGDIR = mpl_config_dir() },
  }, function(res)
    backend_state.checking = false
    backend_state.checked = true
    backend_state.ok = (res and res.code == 0) == true
    if on_checked then
      vim.schedule(function()
        on_checked(backend_state.ok)
      end)
    end
  end)
  if not ok then
    backend_state.checking = false
    backend_state.checked = true
    backend_state.ok = false
  end
  return false
end

--- Synchronous check whether math image rendering is currently active and ready.
---@param opts? table
---@return boolean, 'iterm2'|'kitty'|'none'
function M.is_active(opts)
  local proto = M.detect_protocol(opts)
  if proto == 'none' then
    return false, 'none'
  end
  if opts and opts.math_images == false then
    return false, proto
  end
  return backend_state.checked and backend_state.ok, proto
end

--- Check whether any terminal image placement (local images or math images) is enabled.
---@param opts? table
---@return boolean, 'iterm2'|'kitty'|'none'
function M.can_place(opts)
  local proto = M.detect_protocol(opts)
  if proto == 'none' then
    return false, 'none'
  end
  local want_local = not opts or opts.images ~= false
  local want_math = (not opts or opts.math_images ~= false) and backend_state.checked and backend_state.ok
  return (want_local or want_math), proto
end

local function resolve_fg(opts)
  if opts and type(opts.math_image_fg) == 'string' and opts.math_image_fg ~= '' then
    return opts.math_image_fg
  end
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = 'Normal', link = false })
  if ok and type(hl) == 'table' and type(hl.fg) == 'number' then
    return string.format('#%06x', hl.fg)
  end
  return vim.o.background == 'light' and '#1f2328' or '#e6edf3'
end

local function calc_cells(px_w, px_h, max_cols, opts)
  -- Calibrated for Retina / HiDPI terminals at dpi=200, fontsize=18 (~20x42 px per cell)
  local cell_w = (opts and opts.cell_px_w) or 20
  local cell_h = (opts and opts.cell_px_h) or 42
  local cols = math.max(8, math.ceil(px_w / cell_w))
  local rows = math.max(2, math.ceil(px_h / cell_h))
  if max_cols and cols > max_cols then
    local scale = max_cols / cols
    cols = max_cols
    rows = math.max(2, math.ceil(rows * scale))
  end
  rows = math.min(rows, (opts and opts.math_image_max_rows) or 10)
  return cols, rows
end

local function make_key(expr, fg, dpi, fontsize)
  return vim.fn.sha256(expr .. '\0' .. fg .. '\0' .. tostring(dpi) .. '\0' .. tostring(fontsize)):sub(1, 24)
end

--- Lookup cached PNG geometry for `expr`, or trigger async rendering.
--- Returns `{ path, w, h, cols, rows }` when ready, or `nil` (so text fallback displays immediately).
---@param expr string
---@param max_cols integer
---@param opts table
---@param on_ready? fun()
---@return table|nil
function M.get_or_request(expr, max_cols, opts, on_ready)
  if opts and opts.math_images == false then
    return nil
  end
  local proto = M.detect_protocol(opts)
  if proto == 'none' then
    return nil
  end
  if not backend_state.checked then
    M.probe_backend(opts, function(ok)
      if ok and on_ready then
        on_ready()
      end
    end)
    return nil
  end
  if not backend_state.ok then
    return nil
  end

  local fg = resolve_fg(opts)
  local dpi = (opts and opts.math_image_dpi) or 200
  local fontsize = (opts and opts.math_image_fontsize) or 18
  local key = make_key(expr, fg, dpi, fontsize)
  local hit = cache[key]
  if hit then
    if hit.status == 'ok' and vim.fn.filereadable(hit.path) == 1 then
      local cols, rows = calc_cells(hit.w, hit.h, max_cols, opts)
      return { path = hit.path, w = hit.w, h = hit.h, cols = cols, rows = rows }
    end
    return nil
  end

  -- Check disk cache before spawning Python
  local png_path = cache_dir() .. '/' .. key .. '.png'
  local meta_path = cache_dir() .. '/' .. key .. '.json'
  if vim.fn.filereadable(png_path) == 1 and vim.fn.filereadable(meta_path) == 1 then
    local ok_read, lines = pcall(vim.fn.readfile, meta_path)
    if ok_read and lines and #lines > 0 then
      local ok_j, meta = pcall(vim.json.decode, table.concat(lines, '\n'))
      if ok_j and type(meta) == 'table' and meta.width and meta.height then
        cache[key] = { status = 'ok', path = png_path, w = meta.width, h = meta.height }
        local cols, rows = calc_cells(meta.width, meta.height, max_cols, opts)
        return { path = png_path, w = meta.width, h = meta.height, cols = cols, rows = rows }
      end
    end
  end

  cache[key] = { status = 'pending' }
  vim.fn.mkdir(cache_dir(), 'p')
  vim.fn.mkdir(mpl_config_dir(), 'p')
  local py = backend_state.python or resolve_python(opts)
  if not py then
    cache[key] = { status = 'err' }
    return nil
  end

  local cmd = {
    py,
    script_path(),
    '--expr', expr,
    '--out', png_path,
    '--fg', fg,
    '--dpi', tostring(dpi),
    '--fontsize', tostring(fontsize),
  }
  local ok = pcall(vim.system, cmd, {
    text = true,
    timeout = 20000,
    env = { MPLCONFIGDIR = mpl_config_dir() },
  }, function(res)
    if res and res.code == 0 and res.stdout and vim.trim(res.stdout) ~= '' then
      local ok_j, meta = pcall(vim.json.decode, vim.trim(res.stdout))
      if ok_j and type(meta) == 'table' and meta.ok and meta.width and meta.height then
        pcall(vim.fn.writefile, { vim.json.encode(meta) }, meta_path)
        cache[key] = { status = 'ok', path = png_path, w = meta.width, h = meta.height }
        if on_ready then
          vim.schedule(on_ready)
        end
        return
      end
    end
    cache[key] = { status = 'err' }
  end)
  if not ok then
    cache[key] = { status = 'err' }
  end
  return nil
end

-- ============================================================================
-- Low-level Terminal Escape Emission (with tmux passthrough)
-- ============================================================================

local function wrap_tmux(seq)
  if not (vim.env.TMUX and vim.env.TMUX ~= '') then
    return seq
  end
  return '\27Ptmux;' .. seq:gsub('\27', '\27\27') .. '\27\\'
end

local function write_tty(seq)
  if not seq or seq == '' then
    return
  end
  if vim.api.nvim_ui_send then
    pcall(vim.api.nvim_ui_send, seq)
    return
  end
  local ok, f = pcall(io.open, '/dev/tty', 'wb')
  if ok and f then
    f:write(seq)
    f:flush()
    f:close()
  end
end

local function encode_base64(data)
  if vim.base64 and vim.base64.encode then
    return vim.base64.encode(data)
  end
  return nil
end

local function read_binary(path)
  local f = io.open(path, 'rb')
  if not f then
    return nil
  end
  local data = f:read('*a')
  f:close()
  return data
end

-- ============================================================================
-- Local Image Support (PNG / JPEG / GIF / WebP, pure-Lua header size reader)
-- ============================================================================

local local_img_cache = {} -- abs_path .. ':' .. mtime -> { w, h, fmt }
local converted_cache = {} -- abs_path .. ':' .. mtime -> { status = 'pending'|'ok'|'err', path }
local cropped_cache = {} -- crop_key -> { status = 'pending'|'ok'|'err', path }

local function u16be(s, i)
  local a, b = s:byte(i, i + 1)
  return a and b and (a * 256 + b) or nil
end

local function u16le(s, i)
  local a, b = s:byte(i, i + 1)
  return a and b and (a + b * 256) or nil
end

local function u32be(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  return a and d and (((a * 256 + b) * 256 + c) * 256 + d) or nil
end

--- Read pixel dimensions and format ('png'|'jpeg'|'gif'|'webp') from a local image file.
--- Pure Lua, zero external dependencies.
---@param path string
---@return integer|nil w, integer|nil h, string|nil fmt
function M.read_image_size(path)
  local f = io.open(path, 'rb')
  if not f then
    return nil
  end
  local head = f:read(65536)
  f:close()
  if not head or #head < 12 then
    return nil
  end

  -- PNG: 89 50 4E 47 0D 0A 1A 0A, IHDR width/height at bytes 17..24
  if head:sub(1, 8) == '\137PNG\r\n\26\n' and #head >= 24 then
    return u32be(head, 17), u32be(head, 21), 'png'
  end

  -- GIF: GIF87a / GIF89a, logical screen width/height at bytes 7..10 (LE)
  local magic6 = head:sub(1, 6)
  if (magic6 == 'GIF87a' or magic6 == 'GIF89a') and #head >= 10 then
    return u16le(head, 7), u16le(head, 9), 'gif'
  end

  -- WebP: RIFF....WEBP
  if head:sub(1, 4) == 'RIFF' and head:sub(9, 12) == 'WEBP' and #head >= 30 then
    local chunk = head:sub(13, 16)
    if chunk == 'VP8 ' then
      local w = u16le(head, 27)
      local h = u16le(head, 29)
      if w and h then
        return bit.band(w, 0x3FFF), bit.band(h, 0x3FFF), 'webp'
      end
    elseif chunk == 'VP8L' and #head >= 25 then
      local b0, b1, b2, b3 = head:byte(22, 25)
      if b3 then
        local bits = b0 + b1 * 256 + b2 * 65536 + b3 * 16777216
        local w = bit.band(bits, 0x3FFF) + 1
        local h = bit.band(bit.rshift(bits, 14), 0x3FFF) + 1
        return w, h, 'webp'
      end
    elseif chunk == 'VP8X' and #head >= 30 then
      local w0, w1, w2 = head:byte(25, 27)
      local h0, h1, h2 = head:byte(28, 30)
      if w2 and h2 then
        return (w0 + w1 * 256 + w2 * 65536) + 1, (h0 + h1 * 256 + h2 * 65536) + 1, 'webp'
      end
    end
  end

  -- JPEG: FF D8, scan for SOF0..SOF3, SOF5..SOF7, SOF9..SOF11, SOF13..SOF15
  if head:byte(1) == 0xFF and head:byte(2) == 0xD8 then
    local pos = 3
    local len = #head
    while pos + 8 < len do
      if head:byte(pos) ~= 0xFF then
        pos = pos + 1
      else
        while pos <= len and head:byte(pos) == 0xFF do
          pos = pos + 1
        end
        if pos > len then
          break
        end
        local marker = head:byte(pos)
        pos = pos + 1
        if marker == 0xD9 or marker == 0xDA then
          break
        end
        if (marker >= 0xC0 and marker <= 0xC3)
          or (marker >= 0xC5 and marker <= 0xC7)
          or (marker >= 0xC9 and marker <= 0xCB)
          or (marker >= 0xCD and marker <= 0xCF) then
          local h = u16be(head, pos + 3)
          local w = u16be(head, pos + 5)
          if w and h and w > 0 and h > 0 then
            return w, h, 'jpeg'
          end
          break
        end
        local seg_len = u16be(head, pos)
        if not seg_len or seg_len < 2 then
          break
        end
        pos = pos + seg_len
      end
    end
  end

  return nil
end

local function resolve_max_rows(opts, win_max_rows)
  local win_cap = win_max_rows and math.max(4, win_max_rows) or nil
  local cfg = opts and opts.image_max_rows
  if type(cfg) == 'number' and cfg > 0 then
    if cfg <= 1 then
      local base = win_cap or 32
      return math.max(4, math.floor(base * cfg))
    end
    return win_cap and math.min(math.floor(cfg), win_cap) or math.floor(cfg)
  end
  return win_cap or 32
end

local function calc_local_image_cells(px_w, px_h, max_cols, opts, size_spec, win_max_rows)
  local cell_w = (opts and opts.image_cell_px_w) or 14
  local cell_h = (opts and opts.image_cell_px_h) or 28
  local max_r = resolve_max_rows(opts, win_max_rows)
  local scale_opt = (opts and tonumber(opts.image_scale)) or 1.0
  local cell_aspect = cell_h / cell_w -- ~2.0 (terminal cells are ~2x taller than wide)
  local img_ratio = px_h / math.max(1, px_w)

  local cols, rows
  local sz = size_spec or {}
  if sz.width_pct then
    local pct = math.max(5, math.min(100, sz.width_pct)) / 100
    cols = math.max(4, math.floor((max_cols or 60) * pct + 0.5))
    if sz.height_pct then
      rows = math.max(2, math.floor(max_r * (math.max(5, math.min(100, sz.height_pct)) / 100) + 0.5))
    elseif sz.height then
      rows = math.max(2, math.ceil((sz.height * scale_opt) / cell_h))
    else
      rows = math.max(2, math.floor((cols * img_ratio / cell_aspect) + 0.5))
    end
  elseif sz.width or sz.height then
    local tw = sz.width and (sz.width * scale_opt) or nil
    local th = sz.height and (sz.height * scale_opt) or nil
    if tw and not th then
      th = tw * img_ratio
    elseif th and not tw then
      tw = th / math.max(0.001, img_ratio)
    end
    cols = math.max(4, math.ceil(tw / cell_w))
    rows = math.max(2, math.ceil(th / cell_h))
  elseif sz.height_pct then
    local pct = math.max(5, math.min(100, sz.height_pct)) / 100
    rows = math.max(2, math.floor(max_r * pct + 0.5))
    cols = math.max(4, math.floor((rows * cell_aspect / math.max(0.001, img_ratio)) + 0.5))
  else
    cols = math.max(8, math.ceil((px_w * scale_opt) / cell_w))
    rows = math.max(2, math.ceil((px_h * scale_opt) / cell_h))
  end

  if max_cols and cols > max_cols then
    local scale = max_cols / cols
    cols = max_cols
    rows = math.max(2, math.floor(rows * scale + 0.5))
  end
  if rows > max_r then
    local scale = max_r / rows
    rows = max_r
    cols = math.max(4, math.floor(cols * scale + 0.5))
  end
  return cols, rows
end

local function normalize_local_path(raw_url, base_dir)
  local s = vim.trim(tostring(raw_url or ''))
  if s == '' then
    return nil
  end
  -- Ignore remote URLs and data URIs
  if s:match('^https?://') or s:match('^data:') then
    return nil
  end
  -- Strip optional Markdown title: path "title" or path 'title'
  if s:sub(1, 1) == '<' then
    local gt = s:find('>', 2, true)
    if gt then
      s = s:sub(2, gt - 1)
    end
  else
    s = s:gsub('%s+["\'].*$', '')
  end
  if s:match('^file://') then
    s = s:gsub('^file://', '')
  end
  -- Decode %XX escapes (e.g. %20 -> space)
  s = s:gsub('%%(%x%x)', function(hex)
    return string.char(tonumber(hex, 16))
  end)
  s = vim.trim(s)
  if s == '' then
    return nil
  end
  if s:sub(1, 1) == '~' then
    s = vim.fn.expand(s)
  elseif s:sub(1, 1) ~= '/' and not s:match('^%a:[/\\]') then
    local root = (base_dir and base_dir ~= '') and base_dir or vim.fn.getcwd()
    s = root .. '/' .. s
  end
  return vim.fs.normalize(s)
end

local function convert_to_png_async(abs_path, cache_key, opts, on_ready)
  local hit = converted_cache[cache_key]
  if hit then
    if hit.status == 'ok' and vim.fn.filereadable(hit.path) == 1 then
      return hit.path
    end
    return nil
  end
  local py = resolve_python(opts)
  if not py then
    converted_cache[cache_key] = { status = 'err' }
    return nil
  end
  local out_dir = vim.fn.stdpath('cache') .. '/mdpreview/img'
  vim.fn.mkdir(out_dir, 'p')
  local out_path = out_dir .. '/' .. vim.fn.sha256(cache_key):sub(1, 24) .. '.png'
  if vim.fn.filereadable(out_path) == 1 then
    converted_cache[cache_key] = { status = 'ok', path = out_path }
    return out_path
  end
  converted_cache[cache_key] = { status = 'pending' }
  local code = 'import sys; from PIL import Image; Image.open(sys.argv[1]).save(sys.argv[2], "PNG")'
  local ok = pcall(vim.system, { py, '-c', code, abs_path, out_path }, { timeout = 8000 }, function(res)
    if res and res.code == 0 and vim.fn.filereadable(out_path) == 1 then
      converted_cache[cache_key] = { status = 'ok', path = out_path }
      if on_ready then
        vim.schedule(on_ready)
      end
    else
      converted_cache[cache_key] = { status = 'err' }
    end
  end)
  if not ok then
    converted_cache[cache_key] = { status = 'err' }
  end
  return nil
end

--- Resolve a local Markdown image path and return terminal placement geometry, or nil.
---@param raw_url string
---@param base_dir string|nil
---@param max_cols integer
---@param opts table
---@param on_ready? fun()
---@param size_spec? { width?: number, width_pct?: number, height?: number, height_pct?: number }
---@param max_rows? integer
---@return table|nil
function M.get_local_image(raw_url, base_dir, max_cols, opts, on_ready, size_spec, max_rows)
  if opts and opts.images == false then
    return nil
  end
  local proto = M.detect_protocol(opts)
  if proto == 'none' then
    return nil
  end
  local abs_path = normalize_local_path(raw_url, base_dir)
  if not abs_path or vim.fn.filereadable(abs_path) ~= 1 then
    return nil
  end
  local stat = vim.uv.fs_stat(abs_path)
  local mtime = stat and stat.mtime and stat.mtime.sec or 0
  local ckey = abs_path .. ':' .. tostring(mtime)

  local meta = local_img_cache[ckey]
  if not meta then
    local w, h, fmt = M.read_image_size(abs_path)
    if not (w and h and w > 0 and h > 0) then
      return nil
    end
    meta = { w = w, h = h, fmt = fmt }
    local_img_cache[ckey] = meta
  end

  local send_path = abs_path
  if proto == 'kitty' and meta.fmt ~= 'png' then
    -- Kitty Graphics f=100 expects PNG bytes; convert JPEG/GIF/WebP via Pillow asynchronously if available.
    send_path = convert_to_png_async(abs_path, ckey, opts, on_ready)
    if not send_path then
      return nil
    end
  end

  local cols, rows = calc_local_image_cells(meta.w, meta.h, max_cols, opts, size_spec, max_rows)
  return {
    path = send_path,
    name = vim.fn.fnamemodify(abs_path, ':t'),
    w = meta.w,
    h = meta.h,
    cols = cols,
    rows = rows,
  }
end

--- Erase previously placed OSC 1337 rectangles directly in the terminal so no ghost
--- pixels remain on cells where Neovim's screen diff sees unchanged spaces.
local function erase_iterm_rects(rects)
  if not rects or #rects == 0 then
    return
  end
  local parts = { '\027[?2026h\0277' }
  local max_r = vim.o.lines
  for _, rect in ipairs(rects) do
    local blank = string.rep(' ', math.max(1, rect.cols))
    for r = rect.r, math.min(max_r, rect.r + rect.rows) do
      table.insert(parts, string.format('\027[%d;%dH%s', r, rect.c, blank))
    end
  end
  table.insert(parts, '\0278\027[?2026l')
  write_tty(table.concat(parts))
end

--- Clear previously placed terminal images for a preview session.
---@param state table
---@param skip_redraw? boolean
function M.clear(state, skip_redraw)
  if not state then
    return
  end
  state.last_sig = nil
  if state.kitty_ids and #state.kitty_ids > 0 then
    local chunks = {}
    for _, id in ipairs(state.kitty_ids) do
      table.insert(chunks, wrap_tmux(string.format('\27_Ga=d,d=i,i=%d,q=2\27\\', id)))
    end
    write_tty(table.concat(chunks))
    state.kitty_ids = {}
  end
  if state.has_iterm_images then
    if not skip_redraw then
      erase_iterm_rects(state.placed_rects)
      state.placed_rects = {}
      state.has_iterm_images = false
      -- `:mode` forces Neovim's TUI to invalidate its screen diff cache (like <C-l>)
      -- and repaint borders/text over any erased image cells.
      pcall(vim.cmd, 'mode')
    end
  end
end

local function crop_image_async(src_path, y0, y1, opts, on_ready)
  local stat = vim.uv.fs_stat(src_path)
  local mtime = stat and stat.mtime and stat.mtime.sec or 0
  local ckey = string.format('%s:%d:%d:%d', src_path, mtime, y0, y1)
  local hit = cropped_cache[ckey]
  if hit then
    if hit.status == 'ok' and vim.fn.filereadable(hit.path) == 1 then
      return hit.path
    end
    return nil
  end
  local py = resolve_python(opts)
  if not py then
    cropped_cache[ckey] = { status = 'err' }
    return nil
  end
  local out_dir = vim.fn.stdpath('cache') .. '/mdpreview/crop'
  vim.fn.mkdir(out_dir, 'p')
  local out_path = out_dir .. '/' .. vim.fn.sha256(ckey):sub(1, 24) .. '.png'
  if vim.fn.filereadable(out_path) == 1 then
    cropped_cache[ckey] = { status = 'ok', path = out_path }
    return out_path
  end
  cropped_cache[ckey] = { status = 'pending' }
  local code = table.concat({
    'import sys',
    'from PIL import Image',
    'im = Image.open(sys.argv[1])',
    'w, h = im.size',
    'y0 = max(0, min(h - 1, int(sys.argv[2])))',
    'y1 = max(y0 + 1, min(h, int(sys.argv[3])))',
    'im.crop((0, y0, w, y1)).save(sys.argv[4], "PNG")',
  }, '; ')
  local ok = pcall(vim.system, { py, '-c', code, src_path, tostring(y0), tostring(y1), out_path }, { timeout = 5000 }, function(res)
    if res and res.code == 0 and vim.fn.filereadable(out_path) == 1 then
      cropped_cache[ckey] = { status = 'ok', path = out_path }
      if on_ready then
        vim.schedule(on_ready)
      end
    else
      cropped_cache[ckey] = { status = 'err' }
    end
  end)
  if not ok then
    cropped_cache[ckey] = { status = 'err' }
  end
  return nil
end

--- Compute pixel crop bounds for a partially scrolled image block.
---@param px_h integer
---@param total_rows integer
---@param clip_top integer
---@param clip_bot integer
---@return integer y0, integer y1
function M.calc_crop_bounds(px_h, total_rows, clip_top, clip_bot)
  total_rows = math.max(1, total_rows)
  local y0 = math.max(0, math.floor(px_h * (clip_top / total_rows)))
  local y1 = math.min(px_h, math.ceil(px_h * ((total_rows - clip_bot) / total_rows)))
  if y1 <= y0 then
    y1 = math.min(px_h, y0 + 1)
  end
  return y0, y1
end

--- Place all visible (and partially scrolled) math & local images inside `prev_win`.
---@param prev_win integer
---@param media_blocks table[]
---@param opts table
---@param state table
---@param force? boolean
---@param on_async_ready? fun()
function M.place_all(prev_win, media_blocks, opts, state, force, on_async_ready)
  local active, proto = M.can_place(opts)
  if not active or not media_blocks or #media_blocks == 0 or not vim.api.nvim_win_is_valid(prev_win) then
    M.clear(state)
    return
  end

  pcall(vim.cmd, 'redraw')
  local pos = vim.fn.win_screenpos(prev_win)
  local win_row = pos[1]
  local win_h = vim.api.nvim_win_get_height(prev_win)
  local has_winbar = (vim.wo[prev_win].winbar or '') ~= ''
  local content_top = win_row + (has_winbar and 1 or 0)
  local content_bot = win_row + win_h - 1

  local plan = {}
  local sig_parts = {}
  for _, blk in ipairs(media_blocks) do
    local info
    if blk.kind == 'file' then
      info = M.get_local_image(blk.src, blk.base_dir, blk.max_cols, opts, on_async_ready, blk.size_spec, blk.max_rows)
    else
      info = M.get_or_request(blk.expr, blk.max_cols, opts)
    end
    if info then
      local buf_start_lnum = blk.start_row + 1
      local buf_end_lnum = blk.end_row + 1
      local total_rows = math.max(1, buf_end_lnum - buf_start_lnum + 1)
      local col_byte = blk.col_byte or 1

      -- Determine exact visible slice [first_vis..last_vis] using screenpos()
      local first_vis, last_vis, vis_r, vis_c
      for idx = 0, total_rows - 1 do
        local sp = vim.fn.screenpos(prev_win, buf_start_lnum + idx, col_byte)
        if sp and sp.row >= content_top and sp.row <= content_bot then
          if not first_vis then
            first_vis = idx
            vis_r = sp.row
            vis_c = sp.col
          end
          last_vis = idx
        end
      end

      if first_vis ~= nil and last_vis ~= nil then
        local clip_top = first_vis
        local clip_bot = (total_rows - 1) - last_vis
        local vis_rows = last_vis - first_vis + 1

        if clip_top == 0 and clip_bot == 0 then
          table.insert(plan, {
            r = vis_r,
            c = vis_c,
            cols = info.cols,
            rows = info.rows,
            path = info.path,
            name = info.name,
          })
          table.insert(sig_parts, string.format('%d:%d:%d:%d:%s', vis_r, vis_c, info.cols, info.rows, info.path))
        elseif info.w and info.h and info.h > 1 then
          local y0, y1 = M.calc_crop_bounds(info.h, total_rows, clip_top, clip_bot)
          if proto == 'kitty' then
            -- Kitty Graphics supports native source rectangle cropping (y, h) with zero external tools
            table.insert(plan, {
              r = vis_r,
              c = vis_c,
              cols = info.cols,
              rows = vis_rows,
              path = info.path,
              name = info.name,
              crop_y = y0,
              crop_h = math.max(1, y1 - y0),
            })
            table.insert(sig_parts, string.format('%d:%d:%d:%d:%s:%d:%d', vis_r, vis_c, info.cols, vis_rows, info.path, y0, y1))
          else
            -- iTerm2 / WezTerm OSC 1337: crop slice asynchronously via Pillow and cache
            local cropped_path = crop_image_async(info.path, y0, y1, opts, on_async_ready)
            if cropped_path then
              table.insert(plan, {
                r = vis_r,
                c = vis_c,
                cols = info.cols,
                rows = vis_rows,
                path = cropped_path,
                name = info.name,
              })
              table.insert(sig_parts, string.format('%d:%d:%d:%d:%s', vis_r, vis_c, info.cols, vis_rows, cropped_path))
            end
          end
        end
      end
    end
  end

  local sig = table.concat(sig_parts, '|')
  if not force and sig ~= '' and state.last_sig == sig then
    return
  end

  local sig_changed = state.last_sig ~= sig
  -- For iTerm2/WezTerm, avoid triggering an extra full-screen redraw! when re-stamping at the exact same coords
  M.clear(state, proto == 'iterm2' and not sig_changed)
  if #plan == 0 then
    return
  end

  state.kitty_ids = state.kitty_ids or {}
  local new_rects = {}
  local seqs = {}
  for _, item in ipairs(plan) do
    local name_b64 = encode_base64(item.name or 'math.png') or ''
    if proto == 'iterm2' then
      local raw = read_binary(item.path)
      local b64 = raw and encode_base64(raw) or nil
      if b64 then
        local osc = string.format(
          '\27]1337;File=name=%s;inline=1;size=%d;width=%d;height=%d;preserveAspectRatio=1;doNotMoveCursor=1:%s\7',
          name_b64,
          #raw,
          item.cols,
          item.rows,
          b64
        )
        table.insert(seqs, string.format('\027[%d;%dH%s', item.r, item.c, wrap_tmux(osc)))
        table.insert(new_rects, { r = item.r, c = item.c, rows = item.rows, cols = item.cols })
        state.has_iterm_images = true
      end
    elseif proto == 'kitty' then
      -- Direct chunked transfer (t=d) works both locally and over SSH (e.g. Ghostty / Kitty -> Linux SSH)
      local raw = read_binary(item.path)
      local b64 = raw and encode_base64(raw) or nil
      if b64 then
        next_kitty_id = next_kitty_id + 1
        local id = next_kitty_id
        local chunk_size = 4096
        local chunks = {}
        local total = #b64
        local pos_b = 1
        local first = true
        local crop_params = (item.crop_y and item.crop_h)
          and string.format(',y=%d,h=%d', item.crop_y, item.crop_h)
          or ''
        while pos_b <= total do
          local chunk = b64:sub(pos_b, math.min(total, pos_b + chunk_size - 1))
          pos_b = pos_b + chunk_size
          local more = pos_b <= total and 1 or 0
          local apc
          if first then
            apc = string.format(
              '\27_Ga=T,f=100,t=d,i=%d,c=%d,r=%d%s,C=1,q=2,m=%d;%s\27\\',
              id,
              item.cols,
              item.rows,
              crop_params,
              more,
              chunk
            )
            first = false
          else
            apc = string.format('\27_Gm=%d,q=2;%s\27\\', more, chunk)
          end
          table.insert(chunks, wrap_tmux(apc))
        end
        table.insert(seqs, string.format('\027[%d;%dH%s', item.r, item.c, table.concat(chunks)))
        table.insert(state.kitty_ids, id)
      end
    end
  end

  if #seqs > 0 then
    state.last_sig = sig
    if #new_rects > 0 then
      state.placed_rects = new_rects
    end
    pcall(vim.cmd, 'redraw')
    -- Explicitly restore Neovim's screen cursor position inside a Synchronized Update frame
    -- so terminal cursor state never desyncs from Neovim's TUI (fixes WezTerm left-pane tearing).
    local restore_pos = ''
    local cur_win = vim.api.nvim_get_current_win()
    if vim.api.nvim_win_is_valid(cur_win) then
      local cur = vim.api.nvim_win_get_cursor(cur_win)
      local csp = vim.fn.screenpos(cur_win, cur[1], cur[2] + 1)
      if csp and csp.row > 0 and csp.col > 0 then
        restore_pos = string.format('\027[%d;%dH', csp.row, csp.col)
      end
    end
    local payload = '\027[?2026h\0277' .. table.concat(seqs) .. '\0278' .. restore_pos .. '\027[?2026l'
    write_tty(payload)
  end
end

function M.clear_cache()
  cache = {}
  local_img_cache = {}
  converted_cache = {}
  cropped_cache = {}
end

return M
