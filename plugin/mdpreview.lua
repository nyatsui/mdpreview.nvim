if vim.g.loaded_mdpreview then
  return
end
vim.g.loaded_mdpreview = 1

vim.api.nvim_create_user_command('MdPreview', function()
  require('mdpreview').toggle()
end, { desc = 'Toggle live side-by-side Markdown preview in terminal' })

vim.api.nvim_create_user_command('MdPreviewToggle', function()
  require('mdpreview').toggle()
end, { desc = 'Toggle live side-by-side Markdown preview in terminal' })

vim.api.nvim_create_user_command('MdPreviewOpen', function()
  require('mdpreview').open()
end, { desc = 'Open live side-by-side Markdown preview' })

vim.api.nvim_create_user_command('MdPreviewClose', function()
  require('mdpreview').close()
end, { desc = 'Close live side-by-side Markdown preview' })

vim.api.nvim_create_user_command('MdPreviewToc', function()
  require('mdpreview').toc()
end, { desc = 'Open Markdown Table of Contents picker' })

vim.api.nvim_create_user_command('MdPreviewRefresh', function()
  require('mdpreview').refresh()
end, { desc = 'Force refresh Markdown preview' })

vim.api.nvim_create_user_command('MdPreviewImages', function()
  require('mdpreview').toggle_images()
end, { desc = 'Toggle inline local image rendering in Markdown preview' })

vim.api.nvim_create_user_command('MdPreviewMathMode', function()
  require('mdpreview').toggle_math_images()
end, { desc = 'Toggle graphical LaTeX math images vs 2D Unicode text' })

vim.api.nvim_create_user_command('MdPreviewTableBorders', function()
  require('mdpreview').toggle_table_borders()
end, { desc = 'Toggle horizontal border lines between Markdown table rows' })
