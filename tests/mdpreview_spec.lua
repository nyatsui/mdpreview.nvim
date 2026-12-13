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
      t.ok(res.lines[3]:find('┝', 1, true) and res.lines[3]:find('━', 1, true), 'heavy header separator')
      t.ok(has_line(res.lines, '└'), 'has bottom border')

      -- With table_row_separator = true: thin ├─┼─┤ appears between data rows
      local sep = mdpreview.render_lines({
        '| 項目 | 値 | 説明 |',
        '| :--- | ---: | :---: |',
        '| 精度 | 99.5% | **高精度** |',
        '| 速度 | `12ms` | 高速 |',
      }, 80, { table_row_separator = true })
      t.eq(#sep.lines, 7, 'expected 7 lines with row separator')
      t.ok(sep.lines[3]:find('┝', 1, true), 'heavy header separator')
      t.ok(sep.lines[5]:find('├', 1, true) and sep.lines[5]:find('─', 1, true), 'light row separator between data rows')
      t.eq(vim.fn.strdisplaywidth(sep.lines[5]), vim.fn.strdisplaywidth(sep.lines[1]), 'row separator shares exact width')
    end,
  },
  {
    name = 'renders compact 1-line math fallback by default, stacked when configured, and spaced inline math',
    fn = function(t)
      t.eq(Math.prettify('\\alpha + \\beta \\le \\infty'), 'α + β ≤ ∞')
      t.eq(Math.prettify('x^2 + y_i = \\frac{a}{b}'), 'x² + yᵢ = a/b')
      t.eq(Math.prettify('\\sum_{k=1}^n a_k b_k'), '∑ⁿₖ₌₁ aₖ bₖ')
      t.eq(Math.prettify('x \\in \\mathbb{R}'), 'x ∈ ℝ')

      -- Default math_style = 'compact': Cauchy-Schwarz renders on 1 crisp line with ∑ⁿₖ₌₁
      local res = mdpreview.render_lines({
        '## $ \\varepsilon - \\delta $ 論法',
        '任意の $ \\varepsilon > 0 $ と $ x \\in \\mathbb{R} $、価格は $100 and $200。',
        '**The Cauchy-Schwarz Inequality**\\',
        '$$\\left( \\sum_{k=1}^n a_k b_k \\right)^2 \\leq \\left( \\sum_{k=1}^n a_k^2 \\right) \\left( \\sum_{k=1}^n b_k^2 \\right)$$',
        '',
        '$$',
        '\\nabla \\cdot E = \\frac{\\rho}{\\epsilon_0}',
        '$$',
      }, 80)
      t.ok(res.lines[1]:find('ε - δ 論法', 1, true), 'spaced inline math in heading')
      t.ok(res.lines[3]:find('ε > 0', 1, true) and res.lines[3]:find('x ∈ ℝ', 1, true), 'spaced inline math & blackboard R')
      t.ok(res.lines[3]:find('$100 and $200', 1, true), 'currency prose preserved')
      t.eq(res.lines[4], ' The Cauchy-Schwarz Inequality', 'trailing backslash stripped')
      -- Compact Cauchy-Schwarz fits in 3 total box lines (top, 1 body line, bottom)
      t.ok(res.lines[5]:find('╭─ math', 1, true) and res.lines[5]:find('╮', 1, true), 'top border closed')
      t.ok(res.lines[6]:find('∑ⁿₖ₌₁ aₖ bₖ', 1, true) and res.lines[6]:find('∑ⁿₖ₌₁ aₖ²', 1, true), '1-line compact sum')
      t.ok(res.lines[7]:find('╰', 1, true) and res.lines[7]:find('╯', 1, true), 'bottom border closed')
      local box_w = vim.fn.strdisplaywidth(res.lines[5])
      for row = 5, 7 do
        t.eq(vim.fn.strdisplaywidth(res.lines[row]), box_w, 'all compact box rows share exact display width')
      end
      -- Semantic math highlights present (italic vars, ops, delims, nums)
      local seen_hl = {}
      for _, h in ipairs(res.hls) do
        seen_hl[h[4]] = true
      end
      t.ok(seen_hl.MdPreviewMathVar, 'italic variable highlight applied')
      t.ok(seen_hl.MdPreviewMathOp, 'operator highlight applied')
      t.ok(seen_hl.MdPreviewMathDelim, 'delimiter highlight applied')
      t.ok(seen_hl.MdPreviewMathNum, 'number/script highlight applied')
      -- 2D fraction
      t.ok(has_line(res.lines, '∇ · E = ──'), '2D fraction bar on baseline')
      t.ok(has_line(res.lines, 'ρ'), 'fraction numerator')
      t.ok(has_line(res.lines, 'ε₀'), 'fraction denominator')

      -- Explicit math_style = 'stacked': 3-line limits
      local stacked = mdpreview.render_lines({
        '$$\\left( \\sum_{k=1}^n a_k b_k \\right)^2 \\leq \\left( \\sum_{k=1}^n a_k^2 \\right)$$',
      }, 80, { math_style = 'stacked' })
      t.ok(stacked.lines[2]:find('⎛', 1, true) and stacked.lines[2]:find('n', 1, true) and stacked.lines[2]:find('⎞²', 1, true), 'stacked upper limits')
      t.ok(stacked.lines[3]:find('∑', 1, true) and stacked.lines[3]:find('aₖ²', 1, true), 'stacked baseline')
      t.ok(stacked.lines[4]:find('k=1', 1, true) and stacked.lines[4]:find('⎠', 1, true), 'stacked lower limits')
    end,
  },
  {
    name = 'reserves image placeholder rows when hybrid math image backend returns geometry',
    fn = function(t)
      local Image = require('mdpreview.image')
      -- Headless UI must never auto-enable terminal image escapes
      t.eq(Image.detect_protocol({}), 'none', 'headless auto-detects none')
      t.eq(Image.detect_protocol({ image_protocol = 'none' }), 'none', 'explicit none returns none')
      t.eq(Image.detect_protocol({ image_protocol = 'iterm2' }), 'iterm2', 'explicit iterm2 override')
      t.eq(Image.detect_protocol({ image_protocol = 'kitty' }), 'kitty', 'explicit kitty override')
      t.eq(Image.get_or_request('x^2', 40, { image_protocol = 'iterm2', math_images = false }), nil, 'math_images=false disables math png')

      local res = mdpreview.render_lines({
        '$$\\sum_{k=1}^n a_k^2$$',
      }, 80, {
        math_image = function()
          return { path = '/tmp/fake.png', w = 400, h = 84, cols = 30, rows = 3 }
        end,
      })
      t.eq(#res.math_blocks, 1, 'math block recorded')
      t.eq(res.math_blocks[1].rows, 3, 'reserved 3 placeholder rows')
      t.eq(#res.lines, 5, 'top + 3 placeholder rows + bottom')
      t.ok(res.lines[1]:find('╭─ math', 1, true) and res.lines[1]:find('╮', 1, true), 'top closed')
      t.ok(res.lines[5]:find('╰', 1, true) and res.lines[5]:find('╯', 1, true), 'bottom closed')
    end,
  },
  {
    name = 'reads local PNG/GIF headers in pure Lua, renders framed image blocks, ignores https, and toggles cleanly',
    fn = function(t)
      local Image = require('mdpreview.image')
      local tmp_dir = vim.fn.tempname()
      vim.fn.mkdir(tmp_dir, 'p')
      local png_path = tmp_dir .. '/sample.png'
      -- Minimal valid PNG header (8-byte sig + IHDR chunk with 420x210 dimensions)
      local png_bytes = '\137PNG\r\n\26\n'
        .. '\0\0\0\13IHDR'
        .. '\0\0\1\164' -- width = 420 (0x01A4)
        .. '\0\0\0\210' -- height = 210 (0x00D2)
        .. '\8\6\0\0\0'
      local f = assert(io.open(png_path, 'wb'))
      f:write(png_bytes)
      f:close()

      local w, h, fmt = Image.read_image_size(png_path)
      t.eq(w, 420, 'png width parsed')
      t.eq(h, 210, 'png height parsed')
      t.eq(fmt, 'png', 'png format parsed')

      -- Resolves relative path against base_dir and rejects https://
      local info = Image.get_local_image('sample.png', tmp_dir, 60, { image_protocol = 'iterm2', images = true })
      t.ok(info ~= nil, 'relative local PNG resolved')
      t.eq(info.w, 420, 'info width')
      t.eq(info.h, 210, 'info height')
      t.eq(Image.get_local_image('https://example.com/a.png', tmp_dir, 60, { image_protocol = 'iterm2', images = true }), nil, 'https ignored')
      t.eq(Image.get_local_image('sample.png', tmp_dir, 60, { image_protocol = 'iterm2', images = false }), nil, 'images=false disables local image')

      -- Renders framed placeholder for ![Plot](sample.png), size specs (%, px), and <img ...>
      local res = mdpreview.render_lines({
        '![Loss Curve](sample.png)',
        '![Half|50%](sample.png)',
        '![Small](sample.png =200x100)',
        '![Pandoc](sample.png){width=30%}',
        '<img src="sample.png" alt="HTML Fig" width="40%" />',
        '![Remote](https://example.com/a.png)',
      }, 80, {
        base_dir = tmp_dir,
        local_image = function(src, max_cols, size_spec)
          return Image.get_local_image(src, tmp_dir, max_cols, { image_protocol = 'iterm2', images = true }, nil, size_spec)
        end,
      })
      t.eq(#res.media_blocks, 5, '5 local image blocks recorded (remote ignored)')
      t.eq(res.media_blocks[1].kind, 'file', 'media block kind is file')
      t.ok(res.media_blocks[2].size_spec and res.media_blocks[2].size_spec.width_pct == 50, 'Obsidian 50% parsed')
      t.ok(res.media_blocks[3].size_spec and res.media_blocks[3].size_spec.width == 200 and res.media_blocks[3].size_spec.height == 100, 'GFM =200x100 parsed')
      t.ok(res.media_blocks[4].size_spec and res.media_blocks[4].size_spec.width_pct == 30, 'Pandoc {width=30%} parsed')
      t.ok(res.media_blocks[5].size_spec and res.media_blocks[5].size_spec.width_pct == 40, 'HTML width=40% parsed')
      t.ok(res.media_blocks[4].rows < res.media_blocks[2].rows, '30% renders smaller than 50%')
      -- Re-querying with blk.max_cols during placement must produce identical cols/rows (no double-% shrink)
      local placed50 = Image.get_local_image(res.media_blocks[2].src, tmp_dir, res.media_blocks[2].max_cols, { image_protocol = 'iterm2', images = true }, nil, res.media_blocks[2].size_spec, res.media_blocks[2].max_rows)
      t.eq(placed50.rows, res.media_blocks[2].rows, '50% placement rows match reserved rows')
      -- Window-height auto-fit clamps large images cleanly to win_max_rows
      local tall_fit = Image.get_local_image('sample.png', tmp_dir, 120, { image_protocol = 'iterm2', images = true }, nil, { width_pct = 100 }, 12)
      t.ok(tall_fit.rows <= 12, 'clamped to preview window max rows')
      local taller_fit = Image.get_local_image('sample.png', tmp_dir, 120, { image_protocol = 'iterm2', images = true }, nil, { width_pct = 100 }, 40)
      t.ok(taller_fit.rows > tall_fit.rows, 'grows smoothly when preview window is taller')
      -- Partial scroll crop math (16 rows total, top 4 clipped -> 25%..100%; bottom 4 clipped -> 0%..75%)
      local cy0, cy1 = Image.calc_crop_bounds(400, 16, 4, 0)
      t.eq(cy0, 100, 'top 4/16 clip starts at 100px')
      t.eq(cy1, 400, 'top clip ends at full height')
      local by0, by1 = Image.calc_crop_bounds(400, 16, 0, 4)
      t.eq(by0, 0, 'bottom clip starts at 0px')
      t.eq(by1, 300, 'bottom 4/16 clip ends at 300px')
      t.ok(has_line(res.lines, '╭─ 🖼 Loss Curve'), 'markdown image framed with alt caption')
      t.ok(has_line(res.lines, '╭─ 🖼 Half'), 'Obsidian pipe size stripped from caption')
      t.ok(has_line(res.lines, '╭─ 🖼 HTML Fig'), 'html img framed with alt caption')
      t.ok(has_line(res.lines, '🖼 Remote (https://example.com/a.png)'), 'remote image stays text')

      -- Live toggle_images flips s.opts.images cleanly
      mdpreview.setup({ debounce_ms = 10, treesitter_code = false, images = true })
      local src_buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_set_current_buf(src_buf)
      vim.api.nvim_buf_set_lines(src_buf, 0, -1, false, { '![Plot](sample.png)' })
      local s = mdpreview.open(src_buf)
      t.eq(mdpreview.toggle_images(src_buf), false, 'toggle_images switches OFF')
      t.eq(mdpreview.toggle_images(src_buf), true, 'toggle_images switches ON')
      mdpreview.close(src_buf)

      vim.fn.delete(tmp_dir, 'rf')
    end,
  },
  {
    name = 'closes right borders on code blocks and aligns wrapped lines',
    fn = function(t)
      local res = mdpreview.render_lines({
        '```lua',
        'local short = 1',
        'local very_long_line = "1234567890 1234567890 1234567890 1234567890"',
        '```',
      }, 48)
      local w0 = vim.fn.strdisplaywidth(res.lines[1])
      t.ok(res.lines[1]:find('╭─ lua', 1, true) and res.lines[1]:find('╮', 1, true), 'code top closed')
      t.ok(res.lines[#res.lines]:find('╰', 1, true) and res.lines[#res.lines]:find('╯', 1, true), 'code bottom closed')
      for i = 2, #res.lines do
        t.eq(vim.fn.strdisplaywidth(res.lines[i]), w0, 'code box width consistent across wrapped rows')
      end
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

      -- Toggle table row borders ON/OFF live
      t.eq(mdpreview.toggle_table_borders(src_buf), true, 'row borders toggled ON')
      pl = vim.api.nvim_buf_get_lines(s.prev_buf, 0, -1, false)
      t.ok(has_line(pl, '├───'), 'thin row separator rendered when ON')
      t.eq(mdpreview.toggle_table_borders(src_buf), false, 'row borders toggled OFF')
      pl = vim.api.nvim_buf_get_lines(s.prev_buf, 0, -1, false)
      t.ok(not has_line(pl, '├───'), 'thin row separator removed when OFF')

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
