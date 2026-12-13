--- Pure-Lua LaTeX math to Unicode prettifier (zero external dependencies).
--- Used for inline `$...$` and display `$$...$$` when no external renderer (e.g. utftex) is active.
local M = {}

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
  -- Calculus & operators
  sum = '∑', prod = '∏', int = '∫', iint = '∬', iiint = '∭', oint = '∮',
  partial = '∂', nabla = '∇', infty = '∞', sqrt = '√',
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
  hat = '\204\130',   -- U+0302
  bar = '\204\132',   -- U+0304
  tilde = '\204\131', -- U+0303
  dot = '\204\135',   -- U+0307
  ddot = '\204\136',  -- U+0308
  vec = '\226\131\151', -- U+20D7
}

local function map_script(str, tbl, marker)
  if str == '' then
    return ''
  end
  local out = {}
  for idx = 1, #str do
    local ch = str:sub(idx, idx)
    local mapped = tbl[ch]
    if not mapped then
      return marker .. ( #str > 1 and ('(' .. str .. ')') or str )
    end
    table.insert(out, mapped)
  end
  return table.concat(out)
end

local function read_brace_group(s, pos)
  if s:sub(pos, pos) ~= '{' then
    return nil, pos
  end
  local depth = 0
  local i = pos
  while i <= #s do
    local c = s:sub(i, i)
    if c == '\\' then
      i = i + 2
    elseif c == '{' then
      depth = depth + 1
      i = i + 1
    elseif c == '}' then
      depth = depth - 1
      if depth == 0 then
        return s:sub(pos + 1, i - 1), i + 1
      end
      i = i + 1
    else
      i = i + 1
    end
  end
  return nil, pos
end

--- Convert a LaTeX math expression into readable Unicode text.
---@param expr string
---@return string
function M.prettify(expr)
  local s = tostring(expr or '')
  if s == '' then
    return ''
  end

  -- Remove sizing commands like \left, \right, \big, \Big
  s = s:gsub('\\left([%(%)%[%]|%.])', '%1')
  s = s:gsub('\\right([%(%)%[%]|%.])', '%1')
  s = s:gsub('\\left\\([{}])', '%1')
  s = s:gsub('\\right\\([{}])', '%1')
  s = s:gsub('\\[bB]igg?[lr]?%s*', '')
  s = s:gsub('\\,', ' ')
  s = s:gsub('\\;', ' ')
  s = s:gsub('\\:', ' ')
  s = s:gsub('\\!', '')

  -- Handle \frac{a}{b} iteratively (supports one or more levels)
  for _ = 1, 6 do
    local fpos = s:find('\\[dt]?frac%s*{')
    if not fpos then
      break
    end
    local _, brace1 = s:find('\\[dt]?frac%s*', fpos)
    local num, after1 = read_brace_group(s, brace1 + 1)
    if not num then
      break
    end
    local den, after2 = read_brace_group(s, after1)
    if not den then
      break
    end
    local pn = M.prettify(num)
    local pd = M.prettify(den)
    local nstr = (#pn > 2 and pn:find('[%s%+%-]') and ('(' .. pn .. ')')) or pn
    local dstr = (#pd > 2 and pd:find('[%s%+%-]') and ('(' .. pd .. ')')) or pd
    s = s:sub(1, fpos - 1) .. nstr .. '/' .. dstr .. s:sub(after2)
  end

  -- Handle \sqrt{x}
  for _ = 1, 6 do
    local spos = s:find('\\sqrt%s*{')
    if not spos then
      break
    end
    local _, bpos = s:find('\\sqrt%s*', spos)
    local inner, after = read_brace_group(s, bpos + 1)
    if not inner then
      break
    end
    local pi = M.prettify(inner)
    local body = #pi == 1 and pi or ('(' .. pi .. ')')
    s = s:sub(1, spos - 1) .. '√' .. body .. s:sub(after)
  end

  -- Handle accents: \hat{x}, \bar{x}, \vec{x}, \dot{x}, \tilde{x}
  for cmd, comb in pairs(COMBINING) do
    s = s:gsub('\\' .. cmd .. '%s*{([^{}])}', function(ch)
      return ch .. comb
    end)
  end

  -- Unwrap text/font wrappers: \text{...}, \mathrm{...}, \mathbf{...}, \mathcal{...}, \mathbb{...}, \operatorname{...}
  for _ = 1, 4 do
    local changed = false
    for _, wrapper in ipairs({ 'text', 'textrm', 'textbf', 'mathrm', 'mathbf', 'mathit', 'mathsf', 'mathtt', 'mathcal', 'mathbb', 'boldsymbol', 'bm', 'operatorname' }) do
      local pos = s:find('\\' .. wrapper .. '%s*{')
      if pos then
        local _, bpos = s:find('\\' .. wrapper .. '%s*', pos)
        local inner, after = read_brace_group(s, bpos + 1)
        if inner then
          s = s:sub(1, pos - 1) .. inner .. s:sub(after)
          changed = true
        end
      end
    end
    if not changed then
      break
    end
  end

  -- Replace LaTeX symbol commands
  s = s:gsub('\\([A-Za-z]+)', function(cmd)
    return SYMBOLS[cmd] or ('\\' .. cmd)
  end)
  -- Escaped braces / spaces
  s = s:gsub('\\([{}%%&$_#])', '%1')
  s = s:gsub('\\ ', ' ')

  -- Superscripts & subscripts (braced then single char)
  s = s:gsub('%^{([^{}]+)}', function(inner)
    return map_script(inner, SUP, '^')
  end)
  s = s:gsub('_{([^{}]+)}', function(inner)
    return map_script(inner, SUB, '_')
  end)
  s = s:gsub('%^([%w%+%-])', function(ch)
    return map_script(ch, SUP, '^')
  end)
  s = s:gsub('_([%w%+%-])', function(ch)
    return map_script(ch, SUB, '_')
  end)

  -- Collapse redundant whitespace
  s = s:gsub('%s+', ' ')
  return vim.trim(s)
end

return M
