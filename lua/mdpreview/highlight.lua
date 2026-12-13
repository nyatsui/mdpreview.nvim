local M = {}

local HL_GROUPS = {
  MdPreviewH1 = { link = 'Title', bold = true },
  MdPreviewH2 = { link = 'Function', bold = true },
  MdPreviewH3 = { link = 'Statement', bold = true },
  MdPreviewH4 = { link = 'Type', bold = true },
  MdPreviewRule = { link = 'NonText' },
  MdPreviewBold = { bold = true },
  MdPreviewItalic = { italic = true },
  MdPreviewStrike = { strikethrough = true, link = 'Comment' },
  MdPreviewCode = { link = 'String' },
  MdPreviewCodeBlock = { link = 'Normal' },
  MdPreviewCodeBorder = { link = 'Comment' },
  MdPreviewCodeLang = { link = 'Type', bold = true },
  MdPreviewMath = { link = 'Normal' },
  MdPreviewMathVar = { link = 'Normal', italic = true },
  MdPreviewMathOp = { link = 'Special', bold = true },
  MdPreviewMathDelim = { link = 'Comment' },
  MdPreviewMathNum = { link = 'Number' },
  MdPreviewLink = { underline = true, link = 'Identifier' },
  MdPreviewLinkUrl = { link = 'Comment' },
  MdPreviewImage = { link = 'Special' },
  MdPreviewQuote = { link = 'Comment' },
  MdPreviewQuoteBar = { link = 'Special' },
  MdPreviewBullet = { link = 'Special' },
  MdPreviewCheckDone = { link = 'DiagnosticOk' },
  MdPreviewCheckTodo = { link = 'DiagnosticWarn' },
  MdPreviewTableBorder = { link = 'Comment' },
  MdPreviewTableHead = { bold = true, link = 'Title' },
  MdPreviewAlertNote = { link = 'DiagnosticInfo', bold = true },
  MdPreviewAlertTip = { link = 'DiagnosticOk', bold = true },
  MdPreviewAlertImportant = { link = 'Special', bold = true },
  MdPreviewAlertWarn = { link = 'DiagnosticWarn', bold = true },
  MdPreviewAlertCaution = { link = 'DiagnosticError', bold = true },
  MdPreviewBar = { link = 'StatusLine' },
}

function M.setup()
  for name, def in pairs(HL_GROUPS) do
    local spec = { default = true }
    if def.link then
      if def.bold or def.italic or def.underline or def.strikethrough then
        local ok, base = pcall(vim.api.nvim_get_hl, 0, { name = def.link, link = false })
        if ok and type(base) == 'table' then
          spec.fg = base.fg
          spec.ctermfg = base.ctermfg
        end
        spec.bold = def.bold
        spec.italic = def.italic
        spec.underline = def.underline
        spec.strikethrough = def.strikethrough
      else
        spec.link = def.link
      end
    else
      spec.bold = def.bold
      spec.italic = def.italic
      spec.underline = def.underline
      spec.strikethrough = def.strikethrough
    end
    vim.api.nvim_set_hl(0, name, spec)
  end
end

return M
