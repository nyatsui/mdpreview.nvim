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
  if opts.math_images == false or opts.image_protocol == 'none' then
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

--- Synchronous check whether image rendering is currently active and ready.
---@param opts? table
---@return boolean, 'iterm2'|'kitty'|'none'
function M.is_active(opts)
  local proto = M.detect_protocol(opts)
  if proto == 'none' then
    return false, 'none'
  end
  return backend_state.checked and backend_state.ok, proto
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
    state.has_iterm_images = false
    if not skip_redraw then
      pcall(vim.cmd, 'redraw!')
    end
  end
end

--- Place all visible math images inside `prev_win` over their reserved placeholder lines.
---@param prev_win integer
---@param math_blocks table[]
---@param opts table
---@param state table
---@param force? boolean
function M.place_all(prev_win, math_blocks, opts, state, force)
  local active, proto = M.is_active(opts)
  if not active or not math_blocks or #math_blocks == 0 or not vim.api.nvim_win_is_valid(prev_win) then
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
  for _, blk in ipairs(math_blocks) do
    local info = M.get_or_request(blk.expr, blk.max_cols, opts)
    if info then
      local buf_start_lnum = blk.start_row + 1
      local buf_end_lnum = blk.end_row + 1
      -- Use vim.fn.screenpos() so soft-wrapped lines (CJK/prose) above the math block
      -- are accounted for with exact 1-based screen coordinates.
      local sp_top = vim.fn.screenpos(prev_win, buf_start_lnum, blk.col_byte or 1)
      local sp_bot = vim.fn.screenpos(prev_win, buf_end_lnum, 1)
      if sp_top and sp_bot and sp_top.row > 0 and sp_bot.row > 0
        and sp_top.row >= content_top and sp_bot.row <= content_bot then
        local screen_r = sp_top.row
        local screen_c = sp_top.col
        table.insert(plan, { r = screen_r, c = screen_c, info = info })
        table.insert(sig_parts, string.format('%d:%d:%d:%d:%s', screen_r, screen_c, info.cols, info.rows, info.path))
      end
    end
  end

  local sig = table.concat(sig_parts, '|')
  if not force and sig ~= '' and state.last_sig == sig then
    return
  end

  local sig_changed = state.last_sig ~= sig
  -- For iTerm2, avoid triggering an extra full-screen redraw! when re-stamping at the exact same coords
  M.clear(state, proto == 'iterm2' and not sig_changed)
  if #plan == 0 then
    return
  end

  state.kitty_ids = state.kitty_ids or {}
  local seqs = {}
  local name_b64 = encode_base64('math.png') or ''
  for _, item in ipairs(plan) do
    local info = item.info
    if proto == 'iterm2' then
      local raw = read_binary(info.path)
      local b64 = raw and encode_base64(raw) or nil
      if b64 then
        local osc = string.format(
          '\27]1337;File=name=%s;inline=1;size=%d;width=%d;height=%d;preserveAspectRatio=1;doNotMoveCursor=1:%s\7',
          name_b64,
          #raw,
          info.cols,
          info.rows,
          b64
        )
        table.insert(seqs, string.format('\027[%d;%dH%s', item.r, item.c, wrap_tmux(osc)))
        state.has_iterm_images = true
      end
    elseif proto == 'kitty' then
      -- Direct chunked transfer (t=d) works both locally and over SSH (e.g. Ghostty / Kitty -> Linux SSH)
      local raw = read_binary(info.path)
      local b64 = raw and encode_base64(raw) or nil
      if b64 then
        next_kitty_id = next_kitty_id + 1
        local id = next_kitty_id
        local chunk_size = 4096
        local chunks = {}
        local total = #b64
        local pos_b = 1
        local first = true
        while pos_b <= total do
          local chunk = b64:sub(pos_b, math.min(total, pos_b + chunk_size - 1))
          pos_b = pos_b + chunk_size
          local more = pos_b <= total and 1 or 0
          local apc
          if first then
            apc = string.format(
              '\27_Ga=T,f=100,t=d,i=%d,c=%d,r=%d,C=1,q=2,m=%d;%s\27\\',
              id,
              info.cols,
              info.rows,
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
end

return M
