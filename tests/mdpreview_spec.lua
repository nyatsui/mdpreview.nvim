local mdpreview = require('mdpreview')
local Math = require('mdpreview.math')

local function has_line(lines, pat)
  for _, l in ipairs(lines) do
    if l:find(pat, 1, true) then
      return true
    end
  end
  return false
end

return {
  {
    name = 'renders CJK GFM table with equal display widths',
    fn = function(t)
      local res = mdpreview.render_lines({
        '| 項目 | 値 | 説明 |',
        '| :--- | ---: | :---: |',
        '| 精度 | 99.5% | **高精度** |',
        '| 速度 | `12ms` | 高速 |',
      }, 80)
      local widths = {}
      for _, l in ipairs(res.lines) do
        table.insert(widths, vim.fn.strdisplaywidth(l))
      end
      t.ok(#widths == 6, 'expected 6 table lines')
      for i = 2, #widths do
        t.eq(widths[i], widths[1], 'every table row should share exact display width')
      end
      t.ok(has_line(res.lines, '┌'), 'has top border')
      t.ok(has_line(res.lines, '└'), 'has bottom border')
    end,
  },
  {
    name = 'prettifies inline and display LaTeX math into Unicode',
    fn = function(t)
      t.eq(Math.prettify('\\alpha + \\beta \\le \\infty'), 'α + β ≤ ∞')
      t.eq(Math.prettify('x^2 + y_i = \\frac{a}{b}'), 'x² + yᵢ = a/b')
      local res = mdpreview.render_lines({
        'Energy $E = m c^2$ and $\\sum_{i=1}^{n} x_i$.',
        '',
        '$$',
        '\\nabla \\cdot E = \\frac{\\rho}{\\epsilon_0}',
        '$$',
      }, 80)
      t.ok(has_line(res.lines, 'E = m c²'), 'inline math rendered')
      t.ok(has_line(res.lines, '∇ · E = ρ/ε₀'), 'display math rendered')
    end,
  },
  {
    name = 'collects headings for TOC and supports page_width centering',
    fn = function(t)
      local res = mdpreview.render_lines({
        '# Title One',
        'Body',
        '## Section Two',
        '### Sub Three',
      }, 120, { page_width = 60 })
      t.eq(#res.headings, 3, 'heading count')
      t.eq(res.headings[1].level, 1, 'h1 level')
      t.eq(res.headings[1].text, 'Title One', 'h1 text')
      t.eq(res.headings[2].src_line, 3, 'h2 src_line')
      t.eq(res.headings[3].level, 3, 'h3 level')
      -- Centered padding: (120 - 60) / 2 = 30 spaces
      t.ok(res.lines[1]:sub(1, 30) == string.rep(' ', 30), 'centered left margin applied')
    end,
  },
  {
    name = 'renders alerts, checklists, images, and code blocks',
    fn = function(t)
      local res = mdpreview.render_lines({
        '> [!NOTE]',
        '> Important detail',
        '- [x] Done task',
        '- [ ] Pending task',
        '![arch](diagram.png)',
        '```lua',
        'local x = 1',
        '```',
      }, 80)
      t.ok(has_line(res.lines, 'NOTE'), 'alert rendered')
      t.ok(has_line(res.lines, '☑ Done task'), 'checked box')
      t.ok(has_line(res.lines, '☐ Pending task'), 'unchecked box')
      t.ok(has_line(res.lines, '🖼 arch'), 'image rendered')
      t.eq(#res.code_blocks, 1, 'captured 1 code block')
      t.eq(res.code_blocks[1].lang, 'lua', 'code block lang')
    end,
  },
  {
    name = 'live side-by-side split opens, updates, jumps to source, and closes cleanly',
    fn = function(t)
      mdpreview.setup({ debounce_ms = 10, treesitter_code = false })
      local src_buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_set_current_buf(src_buf)
      vim.api.nvim_buf_set_lines(src_buf, 0, -1, false, {
        '# Hello',
        '',
        '| A | B |',
        '| - | - |',
        '| 1 | 2 |',
      })
      local src_win = vim.api.nvim_get_current_win()
      local s = mdpreview.open(src_buf)
      t.ok(s ~= nil, 'session created')
      t.eq(vim.api.nvim_get_current_win(), src_win, 'focus stays on left raw window')
      t.ok(vim.api.nvim_win_is_valid(s.prev_win), 'preview window valid')

      -- Live edit triggers update
      vim.api.nvim_buf_set_lines(src_buf, -1, -1, false, { '| 300 | 400 |' })
      vim.api.nvim_exec_autocmds('TextChanged', { buffer = src_buf })
      vim.wait(200, function()
        local pl = vim.api.nvim_buf_get_lines(s.prev_buf, 0, -1, false)
        return has_line(pl, '│ 300 │ 400 │')
      end, 10)
      local pl = vim.api.nvim_buf_get_lines(s.prev_buf, 0, -1, false)
      t.ok(has_line(pl, '│ 300 │ 400 │'), 'preview updated live')

      -- Jump back to source from preview
      vim.api.nvim_set_current_win(s.prev_win)
      vim.api.nvim_win_set_cursor(s.prev_win, { #pl, 0 })
      t.ok(mdpreview.jump_to_source(), 'jump_to_source succeeded')
      t.eq(vim.api.nvim_get_current_win(), src_win, 'jumped focus to source window')

      -- Close cleanly
      t.ok(mdpreview.close(src_buf), 'close succeeded')
      t.ok(not vim.api.nvim_win_is_valid(s.prev_win), 'preview window closed')
    end,
  },
}
