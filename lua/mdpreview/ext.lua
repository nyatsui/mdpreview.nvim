--- Optional asynchronous external code-block renderers (inspired by sinelaw/fresh).
--- Maps fenced code languages (e.g. mermaid -> termaid, math/latex -> utftex) to
--- external CLI commands when available, with content-hash caching and zero blocking.
local M = {}

local cache = {}   -- key -> { status = 'pending'|'ok'|'err', lines = string[]|nil }
local MAX_CACHE = 256
local cache_order = {}

-- Auto-detected optional renderers when user hasn't overridden them.
M.BUILTIN_RENDERERS = {
  mermaid = { 'termaid' },
  math = { 'utftex' },
  latex = { 'utftex' },
}

local function strip_ansi(str)
  return (tostring(str or ''):gsub('\27%[[0-9;?]*[ -/]*[@-~]', ''):gsub('\r', ''))
end

local function make_key(lang, width, code)
  local hash = vim.fn.sha256(lang .. '\0' .. tostring(width) .. '\0' .. code)
  return lang .. ':' .. hash:sub(1, 24)
end

local function cache_put(key, entry)
  if not cache[key] then
    table.insert(cache_order, key)
    if #cache_order > MAX_CACHE then
      local oldest = table.remove(cache_order, 1)
      cache[oldest] = nil
    end
  end
  cache[key] = entry
end

--- Resolve command array for a language, or nil if unavailable/disabled.
---@param lang string
---@param opts table
---@return string[]|nil
function M.resolve_cmd(lang, opts)
  lang = tostring(lang or ''):lower()
  if lang == '' then
    return nil
  end
  local user_map = opts and opts.code_renderers or {}
  local spec = user_map[lang]
  if spec == false then
    return nil
  end
  if spec == nil and (not opts or opts.auto_detect_renderers ~= false) then
    spec = M.BUILTIN_RENDERERS[lang]
  end
  if not spec then
    return nil
  end
  local cmd = type(spec) == 'string' and { spec } or spec
  if type(cmd) ~= 'table' or not cmd[1] or vim.fn.executable(cmd[1]) ~= 1 then
    return nil
  end
  return cmd
end

--- Lookup cached rendered lines for a code block; triggers async execution on miss.
---@param lang string
---@param code string
---@param width integer
---@param opts table
---@param on_ready fun()|nil
---@return string[]|nil
function M.get_or_request(lang, code, width, opts, on_ready)
  local cmd = M.resolve_cmd(lang, opts)
  if not cmd then
    return nil
  end
  local key = make_key(lang, width, code)
  local hit = cache[key]
  if hit then
    if hit.status == 'ok' then
      return hit.lines
    end
    return nil
  end

  cache_put(key, { status = 'pending' })
  local ok = pcall(vim.system, cmd, { stdin = code, text = true, timeout = 4000 }, function(res)
    if res and res.code == 0 and res.stdout and vim.trim(res.stdout) ~= '' then
      local cleaned = strip_ansi(res.stdout)
      local out_lines = vim.split(cleaned, '\n', { plain = true })
      while #out_lines > 0 and out_lines[#out_lines] == '' do
        table.remove(out_lines)
      end
      if #out_lines > 0 then
        cache_put(key, { status = 'ok', lines = out_lines })
        if on_ready then
          vim.schedule(on_ready)
        end
        return
      end
    end
    cache_put(key, { status = 'err' })
  end)
  if not ok then
    cache_put(key, { status = 'err' })
  end
  return nil
end

function M.clear_cache()
  cache = {}
  cache_order = {}
end

return M
