--- Pure-Lua LaTeX math renderer (zero external dependencies).
--- Supports:
---   - M.prettify(expr): clean single-line Unicode math for inline `$...$`
---   - M.render_block(expr): 2D multi-line box layout for display `$$...$$` / ```math```
---     (stacked limits on \sum/\prod/\int/\lim, 2D \frac, tall \left...\right delimiters,
---      non-overlapping vertical sub/superscripts).
local M = {}

local function dwidth(s)
  return vim.fn.strdisplaywidth(s or '')
end

local SYMBOLS = {
  -- Lowercase Greek
  alpha = 'α', beta = 'β', gamma = 'γ', delta = 'δ', epsilon = 'ε',
  varepsilon = 'ε', zeta = 'ζ', eta = 'η', theta = 'θ', vartheta = 'ϑ',
  iota = 'ι', kappa = 'κ', lambda = 'λ', mu = 'μ', nu = 'ν',
  xi = 'ξ', pi = 'π', varpi = 'ϖ', rho = 'ρ', varrho = 'ϱ',
  sigma = 'σ', varsigma = 'ς', tau = 'τ', upsilon = 'υ', phi = 'φ',
  varphi = 'ϕ', chi = 'χ', psi = 'ψ', omega = 'ω',
  -- Uppercase Greek
  Gamma = 'Γ', Delta = 'Δ', Theta = 'Θ', Lambda = 'Λ', Xi = 'Ξ',
  Pi = 'Π', Sigma = 'Σ', Upsilon = 'Υ', Phi = 'Φ', Psi = 'Ψ', Omega = 'Ω',
  -- Calculus & big operators
  sum = '∑', prod = '∏', coprod = '∐',
  int = '∫', iint = '∬', iiint = '∭', oint = '∮',
  bigcup = '⋃', bigcap = '⋂', bigoplus = '⨁', bigotimes = '⨂',
  partial = '∂', nabla = '∇', infty = '∞', sqrt = '√',
  -- Operators
  pm = '±', mp = '∓', times = '×', cdot = '·', div = '÷', ast = '∗',
  circ = '∘', bullet = '•', oplus = '⊕', otimes = '⊗',
  -- Relations
  le = '≤', leq = '≤', ge = '≥', geq = '≥', ne = '≠', neq = '≠',
  approx = '≈', equiv = '≡', sim = '∼', simeq = '≃', cong = '≅',
  propto = '∝', ll = '≪', gg = '≫',
  -- Set & logic
  ['in'] = '∈', notin = '∉', ni = '∋', subset = '⊂', subseteq = '⊆',
  supset = '⊃', supseteq = '⊇', cup = '∪', cap = '∩', setminus = '∖',
  emptyset = '∅', varnothing = '∅', forall = '∀', exists = '∃',
  neg = '¬', lnot = '¬', land = '∧', lor = '∨', top = '⊤', bot = '⊥',
  -- Arrows
  to = '→', rightarrow = '→', leftarrow = '←', leftrightarrow = '↔',
  Rightarrow = '⇒', Leftarrow = '⇐', Leftrightarrow = '⇔', iff = '⇔',
  implies = '⇒', mapsto = '↦', uparrow = '↑', downarrow = '↓',
  -- Geometry & misc
  dots = '…', ldots = '…', cdots = '⋯', vdots = '⋮', ddots = '⋱',
  angle = '∠', perp = '⊥', parallel = '∥', deg = '°',
  ell = 'ℓ', hbar = 'ℏ', Re = 'ℜ', Im = 'ℑ', aleph = 'ℵ',
  langle = '⟨', rangle = '⟩', lceil = '⌈', rceil = '⌉', lfloor = '⌊', rfloor = '⌋',
  quad = '  ', qquad = '    ',
  -- Named functions
  sin = 'sin', cos = 'cos', tan = 'tan', cot = 'cot', sec = 'sec', csc = 'csc',
  arcsin = 'arcsin', arccos = 'arccos', arctan = 'arctan',
  sinh = 'sinh', cosh = 'cosh', tanh = 'tanh',
  log = 'log', ln = 'ln', exp = 'exp', det = 'det', dim = 'dim', ker = 'ker',
  deg_fn = 'deg', gcd = 'gcd', Pr = 'Pr', arg = 'arg',
  lim = 'lim', limsup = 'lim sup', liminf = 'lim inf',
  max = 'max', min = 'min', sup = 'sup', inf = 'inf',
  argmax = 'arg max', argmin = 'arg min',
}

local BIG_OPS = {
  sum = true, prod = true, coprod = true,
  int = true, iint = true, iiint = true, oint = true,
  bigcup = true, bigcap = true, bigoplus = true, bigotimes = true,
  lim = true, limsup = true, liminf = true,
  max = true, min = true, sup = true, inf = true,
  argmax = true, argmin = true,
}

local BIN_REL_OPS = {
  ['='] = true, ['+'] = true, ['-'] = true, ['<'] = true, ['>'] = true,
  le = true, leq = true, ge = true, geq = true, ne = true, neq = true,
  approx = true, equiv = true, sim = true, simeq = true, cong = true,
  propto = true, ll = true, gg = true,
  pm = true, mp = true, times = true, cdot = true, div = true,
  oplus = true, otimes = true,
  ['in'] = true, notin = true, subset = true, subseteq = true,
  supset = true, supseteq = true, cup = true, cap = true,
  to = true, rightarrow = true, leftarrow = true, leftrightarrow = true,
  Rightarrow = true, Leftarrow = true, Leftrightarrow = true, iff = true,
  implies = true, mapsto = true,
}

local SUP = {
  ['0'] = '⁰', ['1'] = '¹', ['2'] = '²', ['3'] = '³', ['4'] = '⁴',
  ['5'] = '⁵', ['6'] = '⁶', ['7'] = '⁷', ['8'] = '⁸', ['9'] = '⁹',
  ['+'] = '⁺', ['-'] = '⁻', ['='] = '⁼', ['('] = '⁽', [')'] = '⁾',
  n = 'ⁿ', i = 'ⁱ', T = 'ᵀ',
}

local SUB = {
  ['0'] = '₀', ['1'] = '₁', ['2'] = '₂', ['3'] = '₃', ['4'] = '₄',
  ['5'] = '₅', ['6'] = '₆', ['7'] = '₇', ['8'] = '₈', ['9'] = '₉',
  ['+'] = '₊', ['-'] = '₋', ['='] = '₌', ['('] = '₍', [')'] = '₎',
  a = 'ₐ', e = 'ₑ', h = 'ₕ', i = 'ᵢ', j = 'ⱼ', k = 'ₖ', l = 'ₗ',
  m = 'ₘ', n = 'ₙ', o = 'ₒ', p = 'ₚ', r = 'ᵣ', s = 'ₛ', t = 'ₜ',
  u = 'ᵤ', v = 'ᵥ', x = 'ₓ',
}

local COMBINING = {
  hat = '\204\130',
  bar = '\204\132',
  tilde = '\204\131',
  dot = '\204\135',
  ddot = '\204\136',
  vec = '\226\131\151',
}

local BLACKBOARD = {
  C = 'ℂ', H = 'ℍ', N = 'ℕ', P = 'ℙ', Q = 'ℚ', R = 'ℝ', Z = 'ℤ', E = '𝔼',
}

local TEXT_WRAPPERS = {
  text = true, textrm = true, textbf = true, textit = true,
  mathrm = true, mathbf = true, mathit = true, mathsf = true,
  mathtt = true, mathcal = true, boldsymbol = true,
  bm = true, operatorname = true,
}

local SKIP_CMDS = {
  big = true, Big = true, bigg = true, Bigg = true,
  bigl = true, Bigl = true, biggl = true, Biggl = true,
  bigr = true, Bigr = true, biggr = true, Biggr = true,
  displaystyle = true, textstyle = true, scriptstyle = true,
  limits = true, nolimits = true,
}

local function try_map_script(str, tbl)
  if str == '' then
    return nil
  end
  local out = {}
  for idx = 1, #str do
    local ch = str:sub(idx, idx)
    local mapped = tbl[ch]
    if not mapped then
      return nil
    end
    table.insert(out, mapped)
  end
  return table.concat(out)
end

-- ============================================================================
-- Tokenizer & Recursive-Descent Parser
-- ============================================================================

local function tokenize(src)
  local tokens = {}
  local i, len = 1, #src
  while i <= len do
    local c = src:sub(i, i)
    if c:match('%s') then
      local j = i + 1
      while j <= len and src:sub(j, j):match('%s') do
        j = j + 1
      end
      table.insert(tokens, { kind = 'space', val = ' ' })
      i = j
    elseif c == '\\' then
      if i == len then
        i = i + 1
      else
        local nxt = src:sub(i + 1, i + 1)
        if nxt:match('[A-Za-z]') then
          local j = i + 2
          while j <= len and src:sub(j, j):match('[A-Za-z]') do
            j = j + 1
          end
          table.insert(tokens, { kind = 'cmd', val = src:sub(i + 1, j - 1) })
          i = j
        elseif nxt == ',' or nxt == ';' or nxt == ':' or nxt == ' ' then
          table.insert(tokens, { kind = 'space', val = ' ' })
          i = i + 2
        elseif nxt == '!' then
          i = i + 2
        elseif nxt == '\\' then
          table.insert(tokens, { kind = 'newline', val = '\\\\' })
          i = i + 2
        elseif nxt == '|' then
          table.insert(tokens, { kind = 'delim_sym', val = '‖' })
          i = i + 2
        else
          table.insert(tokens, { kind = 'char', val = nxt })
          i = i + 2
        end
      end
    elseif c == '{' or c == '}' or c == '^' or c == '_' then
      table.insert(tokens, { kind = c, val = c })
      i = i + 1
    else
      table.insert(tokens, { kind = 'char', val = c })
      i = i + 1
    end
  end
  return tokens
end

local function parse_ast(src)
  local tokens = tokenize(src)
  local pos = 1
  local n = #tokens

  local function peek(off)
    return tokens[pos + (off or 0)]
  end

  local function skip_spaces()
    while pos <= n and tokens[pos].kind == 'space' do
      pos = pos + 1
    end
  end

  local parse_seq
  local parse_atom

  local function read_delim()
    skip_spaces()
    local tok = peek()
    if not tok then
      return '.'
    end
    pos = pos + 1
    if tok.kind == 'char' then
      return tok.val
    elseif tok.kind == 'delim_sym' then
      return tok.val
    elseif tok.kind == 'cmd' then
      return SYMBOLS[tok.val] or tok.val
    end
    return '.'
  end

  local function parse_group_arg()
    skip_spaces()
    local tok = peek()
    if not tok then
      return { type = 'seq', items = {} }
    end
    if tok.kind == '{' then
      pos = pos + 1
      local inner = parse_seq('}')
      if peek() and peek().kind == '}' then
        pos = pos + 1
      end
      return inner
    end
    return parse_atom(true)
  end

  parse_atom = function(no_scripts)
    local tok = peek()
    if not tok then
      return nil
    end
    local node
    if tok.kind == 'space' then
      pos = pos + 1
      return { type = 'space' }
    elseif tok.kind == 'newline' then
      pos = pos + 1
      return { type = 'newline' }
    elseif tok.kind == '{' then
      pos = pos + 1
      node = parse_seq('}')
      if peek() and peek().kind == '}' then
        pos = pos + 1
      end
    elseif tok.kind == 'cmd' then
      pos = pos + 1
      local cmd = tok.val
      if SKIP_CMDS[cmd] then
        return { type = 'noop' }
      elseif cmd == 'left' then
        local ldelim = read_delim()
        local inner = parse_seq('right')
        local rdelim = '.'
        if peek() and peek().kind == 'cmd' and peek().val == 'right' then
          pos = pos + 1
          rdelim = read_delim()
        end
        node = { type = 'delim', left = ldelim, right = rdelim, body = inner }
      elseif cmd == 'frac' or cmd == 'dfrac' or cmd == 'tfrac' then
        local num = parse_group_arg()
        local den = parse_group_arg()
        node = { type = 'frac', num = num, den = den }
      elseif cmd == 'sqrt' then
        skip_spaces()
        -- Optional [n] root index
        local root_idx
        if peek() and peek().kind == 'char' and peek().val == '[' then
          pos = pos + 1
          local buf = {}
          while pos <= n and not (tokens[pos].kind == 'char' and tokens[pos].val == ']') do
            table.insert(buf, tokens[pos].val)
            pos = pos + 1
          end
          if peek() and peek().kind == 'char' and peek().val == ']' then
            pos = pos + 1
          end
          root_idx = table.concat(buf)
        end
        local inner = parse_group_arg()
        node = { type = 'sqrt', index = root_idx, body = inner }
      elseif COMBINING[cmd] then
        local inner = parse_group_arg()
        node = { type = 'accent', cmd = cmd, comb = COMBINING[cmd], body = inner }
      elseif cmd == 'mathbb' then
        local inner = parse_group_arg()
        node = { type = 'mathbb', body = inner }
      elseif TEXT_WRAPPERS[cmd] then
        local inner = parse_group_arg()
        node = { type = 'text', body = inner }
      elseif BIG_OPS[cmd] then
        node = { type = 'bigop', cmd = cmd, text = SYMBOLS[cmd] or cmd }
      elseif BIN_REL_OPS[cmd] then
        node = { type = 'binop', cmd = cmd, text = SYMBOLS[cmd] or ('\\' .. cmd) }
      elseif SYMBOLS[cmd] then
        node = { type = 'sym', cmd = cmd, text = SYMBOLS[cmd] }
      else
        node = { type = 'sym', cmd = cmd, text = '\\' .. cmd }
      end
    elseif tok.kind == 'delim_sym' then
      pos = pos + 1
      node = { type = 'sym', text = tok.val }
    elseif tok.kind == 'char' then
      pos = pos + 1
      if BIN_REL_OPS[tok.val] then
        node = { type = 'binop', text = tok.val }
      else
        node = { type = 'sym', text = tok.val }
      end
    elseif tok.kind == '^' or tok.kind == '_' then
      -- Orphan script
      pos = pos + 1
      node = { type = 'sym', text = tok.val }
    else
      pos = pos + 1
      return nil
    end

    if no_scripts or not node or node.type == 'space' or node.type == 'noop' then
      return node
    end

    -- Attach any following _sub and/or ^sup in either order
    local sub, sup
    while true do
      local save = pos
      skip_spaces()
      local t = peek()
      if t and t.kind == '_' and not sub then
        pos = pos + 1
        sub = parse_group_arg()
      elseif t and t.kind == '^' and not sup then
        pos = pos + 1
        sup = parse_group_arg()
      else
        pos = save
        break
      end
    end
    if sub or sup then
      return { type = 'script', base = node, sub = sub, sup = sup }
    end
    return node
  end

  parse_seq = function(stop_kind)
    local items = {}
    while pos <= n do
      local tok = peek()
      if stop_kind == '}' and tok.kind == '}' then
        break
      elseif stop_kind == 'right' and tok.kind == 'cmd' and tok.val == 'right' then
        break
      end
      local atom = parse_atom(false)
      if atom and atom.type ~= 'noop' then
        table.insert(items, atom)
      end
    end
    return { type = 'seq', items = items }
  end

  return parse_seq(nil)
end

-- ============================================================================
-- 2D Box Primitives
-- ============================================================================

local function text_box(s)
  s = tostring(s or '')
  return { lines = { s }, width = dwidth(s), height = 1, baseline = 1 }
end

local function pad_line(s, w, align)
  local gap = math.max(0, w - dwidth(s))
  if gap == 0 then
    return s
  end
  if align == 'center' then
    local l = math.floor(gap / 2)
    return string.rep(' ', l) .. s .. string.rep(' ', gap - l)
  elseif align == 'right' then
    return string.rep(' ', gap) .. s
  end
  return s .. string.rep(' ', gap)
end

local function hcat(boxes)
  if #boxes == 0 then
    return text_box('')
  end
  if #boxes == 1 then
    return boxes[1]
  end
  local max_above, max_below = 0, 0
  for _, b in ipairs(boxes) do
    max_above = math.max(max_above, b.baseline - 1)
    max_below = math.max(max_below, b.height - b.baseline)
  end
  local h = max_above + 1 + max_below
  local base = max_above + 1
  local rows = {}
  for r = 1, h do
    rows[r] = {}
  end
  local total_w = 0
  for _, b in ipairs(boxes) do
    local top_pad = max_above - (b.baseline - 1)
    local blank = string.rep(' ', b.width)
    for r = 1, h do
      local br = r - top_pad
      if br >= 1 and br <= b.height then
        table.insert(rows[r], pad_line(b.lines[br], b.width, 'left'))
      else
        table.insert(rows[r], blank)
      end
    end
    total_w = total_w + b.width
  end
  local lines = {}
  for r = 1, h do
    lines[r] = table.concat(rows[r])
  end
  return { lines = lines, width = total_w, height = h, baseline = base }
end

local function vstack_limits(op_box, sup_box, sub_box)
  local w = op_box.width
  if sup_box then
    w = math.max(w, sup_box.width)
  end
  if sub_box then
    w = math.max(w, sub_box.width)
  end
  local lines = {}
  local base = op_box.baseline
  if sup_box then
    for _, l in ipairs(sup_box.lines) do
      table.insert(lines, pad_line(l, w, 'center'))
    end
    base = base + sup_box.height
  end
  for _, l in ipairs(op_box.lines) do
    table.insert(lines, pad_line(l, w, 'center'))
  end
  if sub_box then
    for _, l in ipairs(sub_box.lines) do
      table.insert(lines, pad_line(l, w, 'center'))
    end
  end
  return { lines = lines, width = w, height = #lines, baseline = base }
end

local function make_delim_column(delim, height, baseline)
  if not delim or delim == '' or delim == '.' then
    return nil
  end
  if height <= 1 then
    return text_box(delim)
  end
  local lines = {}
  if delim == '(' then
    for r = 1, height do
      lines[r] = (r == 1 and '⎛') or (r == height and '⎝') or '⎜'
    end
  elseif delim == ')' then
    for r = 1, height do
      lines[r] = (r == 1 and '⎞') or (r == height and '⎠') or '⎟'
    end
  elseif delim == '[' then
    for r = 1, height do
      lines[r] = (r == 1 and '⎡') or (r == height and '⎣') or '⎢'
    end
  elseif delim == ']' then
    for r = 1, height do
      lines[r] = (r == 1 and '⎤') or (r == height and '⎦') or '⎥'
    end
  elseif delim == '{' then
    for r = 1, height do
      if height == 2 then
        lines[r] = r == 1 and '⎧' or '⎩'
      else
        lines[r] = (r == 1 and '⎧') or (r == height and '⎩') or (r == baseline and '⎨') or '⎪'
      end
    end
  elseif delim == '}' then
    for r = 1, height do
      if height == 2 then
        lines[r] = r == 1 and '⎫' or '⎭'
      else
        lines[r] = (r == 1 and '⎫') or (r == height and '⎭') or (r == baseline and '⎬') or '⎪'
      end
    end
  elseif delim == '|' then
    for r = 1, height do
      lines[r] = '│'
    end
  elseif delim == '‖' then
    for r = 1, height do
      lines[r] = '║'
    end
  else
    for r = 1, height do
      lines[r] = (r == baseline) and delim or string.rep(' ', dwidth(delim))
    end
  end
  return { lines = lines, width = dwidth(lines[1]), height = height, baseline = baseline }
end

local function stack_side_scripts(base, sup, sub)
  -- For tall base (e.g. \left(...\right)^2), align sup at top row and sub at bottom row.
  if base.height > 1 then
    local script_w = math.max(sup and sup.width or 0, sub and sub.width or 0)
    local h = base.height
    local lines = {}
    for r = 1, h do
      local left = pad_line(base.lines[r], base.width, 'left')
      local right = ''
      if sup and r <= sup.height then
        right = pad_line(sup.lines[r], script_w, 'left')
      elseif sub and r > h - sub.height then
        local si = r - (h - sub.height)
        right = pad_line(sub.lines[si], script_w, 'left')
      else
        right = string.rep(' ', script_w)
      end
      lines[r] = left .. right
    end
    return { lines = lines, width = base.width + script_w, height = h, baseline = base.baseline }
  end

  -- Height-1 base: place sup rows above baseline, base on baseline, sub rows below baseline.
  local sup_h = sup and sup.height or 0
  local sub_h = sub and sub.height or 0
  local script_w = math.max(sup and sup.width or 0, sub and sub.width or 0)
  local blank_base = string.rep(' ', base.width)
  local blank_script = string.rep(' ', script_w)
  local lines = {}
  if sup then
    for _, l in ipairs(sup.lines) do
      table.insert(lines, blank_base .. pad_line(l, script_w, 'left'))
    end
  end
  table.insert(lines, pad_line(base.lines[1], base.width, 'left') .. blank_script)
  if sub then
    for _, l in ipairs(sub.lines) do
      table.insert(lines, blank_base .. pad_line(l, script_w, 'left'))
    end
  end
  return {
    lines = lines,
    width = base.width + script_w,
    height = #lines,
    baseline = sup_h + 1,
  }
end

-- ============================================================================
-- Inline (Single-Line) Renderer
-- ============================================================================

local function render_inline_node(node, prev_type, compact)
  if not node then
    return ''
  end
  if node.type == 'space' then
    return ' '
  elseif node.type == 'newline' then
    return ' ; '
  elseif node.type == 'sym' or node.type == 'bigop' then
    return node.text
  elseif node.type == 'binop' then
    if compact or (node.text == '-' and (not prev_type or prev_type == 'binop' or prev_type == 'open')) then
      return node.text
    end
    return ' ' .. node.text .. ' '
  elseif node.type == 'mathbb' then
    local inner = vim.trim(render_inline_node(node.body, nil, compact))
    return (inner:gsub('[A-Z]', function(ch) return BLACKBOARD[ch] or ch end))
  elseif node.type == 'text' then
    return render_inline_node(node.body, nil, compact)
  elseif node.type == 'accent' then
    local inner = vim.trim(render_inline_node(node.body, nil, compact))
    if #inner == 1 then
      return inner .. node.comb
    end
    return inner .. node.comb
  elseif node.type == 'delim' then
    local l = (node.left ~= '.' and node.left) or ''
    local r = (node.right ~= '.' and node.right) or ''
    return l .. vim.trim(render_inline_node(node.body, nil, compact)) .. r
  elseif node.type == 'frac' then
    local num = vim.trim(render_inline_node(node.num, nil, compact))
    local den = vim.trim(render_inline_node(node.den, nil, compact))
    local nstr = (#num > 2 and num:find('[%s%+%-]')) and ('(' .. num .. ')') or num
    local dstr = (#den > 2 and den:find('[%s%+%-]')) and ('(' .. den .. ')') or den
    return nstr .. '/' .. dstr
  elseif node.type == 'sqrt' then
    local inner = vim.trim(render_inline_node(node.body, nil, compact))
    local body = dwidth(inner) <= 1 and inner or ('(' .. inner .. ')')
    local idx = node.index and (try_map_script(node.index, SUP) or node.index) or ''
    return idx .. '√' .. body
  elseif node.type == 'script' then
    local base_str = render_inline_node(node.base, prev_type, compact)
    local sub_str = node.sub and vim.trim(render_inline_node(node.sub, nil, true)) or nil
    local sup_str = node.sup and vim.trim(render_inline_node(node.sup, nil, true)) or nil
    -- For big operators in single-line inline mode, use compact sup-then-sub (∑ⁿₖ₌₁)
    -- when both map cleanly to Unicode scripts, otherwise clear range notation ∑(sub→sup).
    if node.base.type == 'bigop' then
      local msup = sup_str and try_map_script(sup_str, SUP) or nil
      local msub = sub_str and try_map_script(sub_str, SUB) or nil
      if (not sup_str or msup) and (not sub_str or msub) then
        return base_str .. (msup or '') .. (msub or '') .. ' '
      end
      if sub_str and sup_str then
        return base_str .. '(' .. sub_str .. '→' .. sup_str .. ') '
      elseif sub_str then
        return base_str .. '(' .. sub_str .. ') '
      elseif sup_str then
        return base_str .. '^(' .. sup_str .. ') '
      end
      return base_str
    end
    local out = base_str
    if sub_str then
      local mapped = try_map_script(sub_str, SUB)
      out = out .. (mapped or ('_' .. (dwidth(sub_str) > 1 and ('(' .. sub_str .. ')') or sub_str)))
    end
    if sup_str then
      local mapped = try_map_script(sup_str, SUP)
      out = out .. (mapped or ('^' .. (dwidth(sup_str) > 1 and ('(' .. sup_str .. ')') or sup_str)))
    end
    return out
  elseif node.type == 'seq' then
    local parts = {}
    local ptype = nil
    for _, item in ipairs(node.items) do
      if item.type == 'space' then
        if #parts > 0 and not parts[#parts]:match('%s$') then
          table.insert(parts, ' ')
        end
      else
        local s = render_inline_node(item, ptype, compact)
        if s ~= '' then
          if s:sub(1, 1) == ' ' and #parts > 0 and parts[#parts]:match('%s$') then
            s = s:sub(2)
          end
          table.insert(parts, s)
          ptype = item.type
        end
      end
    end
    return (table.concat(parts):gsub('%s+', ' '))
  end
  return ''
end

-- ============================================================================
-- 2D Display Box Renderer
-- ============================================================================

local function render_box(node, prev_type, compact, style)
  if not node then
    return text_box('')
  end
  if node.type == 'space' then
    return text_box(' ')
  elseif node.type == 'sym' or node.type == 'bigop' then
    return text_box(node.text)
  elseif node.type == 'binop' then
    if compact or (node.text == '-' and (not prev_type or prev_type == 'binop' or prev_type == 'open')) then
      return text_box(node.text)
    end
    return text_box(' ' .. node.text .. ' ')
  elseif node.type == 'mathbb' then
    local inner = vim.trim(render_inline_node(node.body, nil, compact))
    return text_box((inner:gsub('[A-Z]', function(ch) return BLACKBOARD[ch] or ch end)))
  elseif node.type == 'text' then
    return text_box(vim.trim(render_inline_node(node.body, nil, compact)))
  elseif node.type == 'accent' then
    local inner = vim.trim(render_inline_node(node.body, nil, compact))
    return text_box(inner .. node.comb)
  elseif node.type == 'delim' then
    local inner = render_box(node.body, nil, compact, style)
    local parts = {}
    local lcol = make_delim_column(node.left, inner.height, inner.baseline)
    local rcol = make_delim_column(node.right, inner.height, inner.baseline)
    if lcol then
      table.insert(parts, lcol)
      table.insert(parts, text_box(' '))
    end
    table.insert(parts, inner)
    if rcol then
      table.insert(parts, text_box(' '))
      table.insert(parts, rcol)
    end
    return hcat(parts)
  elseif node.type == 'frac' then
    local num = render_box(node.num, nil, compact, style)
    local den = render_box(node.den, nil, compact, style)
    local w = math.max(2, num.width, den.width)
    local lines = {}
    for _, l in ipairs(num.lines) do
      table.insert(lines, pad_line(l, w, 'center'))
    end
    table.insert(lines, string.rep('─', w))
    for _, l in ipairs(den.lines) do
      table.insert(lines, pad_line(l, w, 'center'))
    end
    return { lines = lines, width = w, height = #lines, baseline = num.height + 1 }
  elseif node.type == 'sqrt' then
    local inner = render_box(node.body, nil, compact, style)
    if inner.height == 1 then
      local s = vim.trim(inner.lines[1])
      local body = dwidth(s) <= 1 and s or ('(' .. s .. ')')
      local idx = node.index and (try_map_script(node.index, SUP) or node.index) or ''
      return text_box(idx .. '√' .. body)
    end
    local lines = {}
    table.insert(lines, ' ┌' .. string.rep('─', inner.width))
    for r = 1, inner.height do
      local pref = (r == inner.height) and '√│' or ' │'
      table.insert(lines, pref .. pad_line(inner.lines[r], inner.width, 'left'))
    end
    return { lines = lines, width = inner.width + 2, height = #lines, baseline = inner.baseline + 1 }
  elseif node.type == 'script' then
    local base = render_box(node.base, prev_type, compact, style)
    local sup = node.sup and render_box(node.sup, nil, true, style) or nil
    local sub = node.sub and render_box(node.sub, nil, true, style) or nil

    -- Big operator (\sum, \prod, \int, \lim, ...):
    -- In 'compact' mode (default), render 1-line sup-then-sub (∑ⁿₖ₌₁) when all limits map cleanly
    -- to Unicode scripts; otherwise stack vertically above/below so nothing ever collides.
    if node.base.type == 'bigop' then
      if style ~= 'stacked' then
        local sup_s = sup and sup.height == 1 and vim.trim(sup.lines[1]) or nil
        local sub_s = sub and sub.height == 1 and vim.trim(sub.lines[1]) or nil
        local msup = sup_s and try_map_script(sup_s, SUP) or nil
        local msub = sub_s and try_map_script(sub_s, SUB) or nil
        if (not sup or msup) and (not sub or msub) then
          return text_box(base.lines[1] .. (msup or '') .. (msub or ''))
        end
      end
      return vstack_limits(base, sup, sub)
    end

    -- Tall base (e.g. \left(...\right)^2): put superscript on top-right, subscript on bottom-right
    if base.height > 1 then
      if sup and sup.height == 1 then
        local mapped = try_map_script(vim.trim(sup.lines[1]), SUP)
        if mapped then
          sup = text_box(mapped)
        end
      end
      if sub and sub.height == 1 then
        local mapped = try_map_script(vim.trim(sub.lines[1]), SUB)
        if mapped then
          sub = text_box(mapped)
        end
      end
      return stack_side_scripts(base, sup, sub)
    end

    -- Height-1 base with BOTH sup and sub (e.g. a_k^2):
    -- Keep short mappable scripts tightly attached (aₖ²) instead of floating 2 rows apart;
    -- stack vertically only when either script is too complex for Unicode sub/superscripts.
    if sup and sub then
      if sup.height == 1 and sub.height == 1 then
        local msub = try_map_script(vim.trim(sub.lines[1]), SUB)
        local msup = try_map_script(vim.trim(sup.lines[1]), SUP)
        if msub and msup and #vim.trim(sub.lines[1]) <= 3 and #vim.trim(sup.lines[1]) <= 3 then
          return text_box(base.lines[1] .. msub .. msup)
        end
      end
      return stack_side_scripts(base, sup, sub)
    end

    -- Height-1 base with ONLY sup
    if sup then
      if sup.height == 1 then
        local mapped = try_map_script(vim.trim(sup.lines[1]), SUP)
        if mapped then
          return text_box(base.lines[1] .. mapped)
        end
      end
      return stack_side_scripts(base, sup, nil)
    end

    -- Height-1 base with ONLY sub
    if sub then
      if sub.height == 1 then
        local mapped = try_map_script(vim.trim(sub.lines[1]), SUB)
        if mapped then
          return text_box(base.lines[1] .. mapped)
        end
      end
      return stack_side_scripts(base, nil, sub)
    end

    return base
  elseif node.type == 'seq' then
    -- Trim leading/trailing spaces in a sequence
    local items = node.items
    local first, last = 1, #items
    while first <= last and items[first].type == 'space' do
      first = first + 1
    end
    while last >= first and items[last].type == 'space' do
      last = last - 1
    end

    local boxes = {}
    local ptype = nil
    local prev_was_space = false
    for idx = first, last do
      local item = items[idx]
      if item.type == 'space' then
        -- Emit a single space between adjacent atoms (not adjacent to binop which has its own spacing)
        local nxt = items[idx + 1]
        if not compact and #boxes > 0 and not prev_was_space and ptype ~= 'binop' and nxt and nxt.type ~= 'binop' then
          table.insert(boxes, text_box(' '))
          prev_was_space = true
        end
      else
        local b = render_box(item, ptype, compact, style)
        if b.width > 0 then
          -- Ensure a space after a big operator (with or without limits) before the following term
          if (ptype == 'bigop' or (ptype == 'script_bigop')) and not prev_was_space and item.type ~= 'binop' then
            table.insert(boxes, text_box(' '))
          end
          table.insert(boxes, b)
          if item.type == 'script' and item.base and item.base.type == 'bigop' then
            ptype = 'script_bigop'
          else
            ptype = item.type
          end
          prev_was_space = false
        end
      end
    end
    return hcat(boxes)
  end
  return text_box('')
end

--- Convert a LaTeX math expression into clean single-line Unicode text (for inline `$...$`).
---@param expr string
---@return string
function M.prettify(expr)
  local s = vim.trim(tostring(expr or ''))
  if s == '' then
    return ''
  end
  local ast = parse_ast(s)
  return vim.trim(render_inline_node(ast))
end

--- Render a display LaTeX math expression into text lines (for `$$...$$` / ```math```).
---@param expr string
---@param opts? { style?: 'compact'|'stacked' }
---@return string[]
function M.render_block(expr, opts)
  local style = (opts and opts.style) or 'compact'
  local s = vim.trim(tostring(expr or ''))
  if s == '' then
    return { '' }
  end
  -- Split on explicit LaTeX line breaks `\\`
  local chunks = {}
  local start = 1
  while true do
    local bpos = s:find('\\\\', start, true)
    if not bpos then
      table.insert(chunks, vim.trim(s:sub(start)))
      break
    end
    table.insert(chunks, vim.trim(s:sub(start, bpos - 1)))
    start = bpos + 2
  end

  local out = {}
  for cidx, chunk in ipairs(chunks) do
    if chunk ~= '' then
      local ast = parse_ast(chunk)
      local box = render_box(ast, nil, false, style)
      for _, line in ipairs(box.lines) do
        table.insert(out, (line:gsub('%s+$', '')))
      end
      if cidx < #chunks then
        table.insert(out, '')
      end
    end
  end
  return #out > 0 and out or { '' }
end

local DELIM_CHARS = {}
for _, ch in ipairs({
  '(', ')', '[', ']', '{', '}', '⟨', '⟩', '⌈', '⌉', '⌊', '⌋',
  '⎛', '⎜', '⎝', '⎞', '⎟', '⎠', '⎡', '⎢', '⎣', '⎤', '⎥', '⎦',
  '⎧', '⎨', '⎩', '⎫', '⎬', '⎭', '⎪', '│', '║', '─', '┌', ',', ';',
}) do
  DELIM_CHARS[ch] = true
end

local OP_CHARS = {}
for _, ch in ipairs({
  '∑', '∏', '∐', '∫', '∬', '∭', '∮', '⋃', '⋂', '⨁', '⨂',
  '≤', '≥', '≠', '≈', '≡', '∼', '≃', '≅', '∝', '≪', '≫',
  '±', '∓', '×', '·', '÷', '∗', '∘', '⊕', '⊗', '∇', '∂', '√',
  '∈', '∉', '∋', '⊂', '⊆', '⊃', '⊇', '∪', '∩', '∖', '∀', '∃', '¬', '∧', '∨',
  '→', '←', '↔', '⇒', '⇐', '⇔', '↦', '↑', '↓',
  '=', '+', '-', '<', '>', '/', '|',
}) do
  OP_CHARS[ch] = true
end

local SCRIPT_CHARS = {}
for _, v in pairs(SUP) do SCRIPT_CHARS[v] = true end
for _, v in pairs(SUB) do SCRIPT_CHARS[v] = true end

local NAMED_FUNCS = {
  sin = true, cos = true, tan = true, cot = true, sec = true, csc = true,
  arcsin = true, arccos = true, arctan = true, sinh = true, cosh = true, tanh = true,
  log = true, ln = true, exp = true, det = true, dim = true, ker = true,
  gcd = true, arg = true, lim = true, max = true, min = true, sup = true, inf = true, Pr = true,
}

--- Compute semantic highlight spans `{ s, e, hl }` (0-based byte offsets relative to `col_offset`)
--- for a rendered math line so variables are italic, operators stand out, and delimiters recede.
---@param line string
---@param col_offset integer
---@param pfx string
---@return table[]
function M.highlight_line(line, col_offset, pfx)
  local spans = {}
  local i, len = 1, #line

  local function emit(s0, e0, hl)
    if e0 > s0 then
      local last = spans[#spans]
      if last and last.hl == hl and last.e == col_offset + s0 then
        last.e = col_offset + e0
      else
        table.insert(spans, { s = col_offset + s0, e = col_offset + e0, hl = hl })
      end
    end
  end

  while i <= len do
    local b = line:byte(i)
    if b == 32 then
      i = i + 1
    elseif (b >= 65 and b <= 90) or (b >= 97 and b <= 122) then
      local j = i
      while j <= len and line:sub(j, j):match('[A-Za-z]') do
        j = j + 1
      end
      -- Consume any combining diacritic immediately following
      while j <= len and (line:byte(j) == 0xCC or line:byte(j) == 0xCD or (line:byte(j) == 0xE2 and line:byte(j + 1) == 0x83)) do
        local step = line:byte(j) >= 0xE0 and 3 or 2
        j = j + step
      end
      local word = line:sub(i, j - 1)
      local hl = NAMED_FUNCS[word] and (pfx .. 'MathOp') or (pfx .. 'MathVar')
      emit(i - 1, j - 1, hl)
      i = j
    elseif b >= 48 and b <= 57 then
      local j = i
      while j <= len and line:sub(j, j):match('[0-9%.]') do
        j = j + 1
      end
      emit(i - 1, j - 1, pfx .. 'MathNum')
      i = j
    else
      local step = 1
      if b >= 0xF0 then
        step = 4
      elseif b >= 0xE0 then
        step = 3
      elseif b >= 0xC0 then
        step = 2
      end
      local ch = line:sub(i, math.min(len, i + step - 1))
      local hl
      if DELIM_CHARS[ch] then
        hl = pfx .. 'MathDelim'
      elseif OP_CHARS[ch] then
        hl = pfx .. 'MathOp'
      elseif SCRIPT_CHARS[ch] then
        hl = pfx .. 'MathNum'
      elseif b == 0xCE or b == 0xCF then
        -- Greek letters (U+0370..U+03FF)
        hl = pfx .. 'MathVar'
      else
        hl = pfx .. 'Math'
      end
      emit(i - 1, i - 1 + #ch, hl)
      i = i + #ch
    end
  end
  return spans
end

return M
