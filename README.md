# mdpreview.nvim

[![test](https://github.com/nyatsui/mdpreview.nvim/actions/workflows/test.yml/badge.svg)](https://github.com/nyatsui/mdpreview.nvim/actions/workflows/test.yml)

Pure-Lua, zero-dependency **live side-by-side terminal Markdown preview** for Neovim (works over SSH / tmux with no browser required), inspired by [sinelaw/fresh](https://github.com/sinelaw/fresh)'s Markdown preview & compose experience.

## Features

- **Side-by-side real-time editing**: Raw Markdown on the left, live rendered preview on the right (updates automatically on `TextChanged`, `TextChangedI`, `BufWritePost`).
- **CJK-aware GFM tables**: Box-drawing tables (`┌─┬─┐`, `│`, `├─┼─┤`, `└─┴─┘`) with `:---` / `:---:` / `---:` alignment and automatic narrow-pane column wrapping using `strdisplaywidth`.
- **Rich Markdown elements**:
  - H1–H6 headings with accent bars and underlines
  - Fenced code blocks (`╭─ lang ───`) with optional Tree-sitter syntax highlighting (auto-used when a parser is installed)
  - Inline `$...$` and display `$$...$$` LaTeX math:
    - **Hybrid graphical mode**: automatically renders display math as crisp transparent Computer Modern PNG images via **iTerm2 Inline Image (`OSC 1337`)** or **Kitty Graphics Protocol** (Kitty / Ghostty / WezTerm, with automatic `tmux` passthrough) when `matplotlib` is installed in Python.
    - **Pure-Lua 2D Unicode fallback**: on non-image terminals (e.g. PuTTY/KiTTY over SSH, Alacritty, Terminal.app) or without `matplotlib`, renders multi-line 2D math (`\sum`/`\prod`/`\int` stacked limits, 2D `\frac`, tall `\left...\right` delimiters, semantic italic/color highlights) with zero dependencies.
    - **Local inline images (`![alt](path)` / `<img>`)**: displays local PNG / JPEG / GIF / WebP images inline inside framed blocks on WezTerm / iTerm2 (`OSC 1337`) and Kitty / Ghostty (`Kitty Graphics`), with pure-Lua header dimension parsing (zero external deps on WezTerm/iTerm2), relative size specs (`width="50%"`, `width="300"`, `![alt|50%](img.png)`, `![alt](img.png =300x200)`, `{width=50%}`), and automatic fallback to `🖼 alt (path)` on unsupported terminals.
  - GitHub Alerts (`> [!NOTE]`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`), blockquotes, nested lists, task checkboxes (`☐` / `☑`), inline bold/italic/strike/code/links
- **Table of Contents (TOC) & Navigation**:
  - `:MdPreviewToc` (or `t` / `gO` in the preview pane) opens a floating TOC picker that jumps both raw and preview windows
  - `<CR>` in the preview pane jumps directly to the corresponding source line in the raw buffer
  - `]]` / `[[` jump between headings; scroll automatically syncs while editing
- **Optional external block renderers (Fresh-style)**:
  - Automatically uses `termaid` (for `mermaid` blocks) and `utftex` (for `math`/`latex` blocks) asynchronously if installed in `PATH`, or custom commands via `code_renderers`
  - Falls back seamlessly to pure Lua with zero errors when not installed
- **Configurable reading width (`page_width`)**: Optionally cap and center content width in wide panes.

## Installation (`lazy.nvim`)

```lua
{
  "nyatsui/mdpreview.nvim",
  cmd = {
    "MdPreview",
    "MdPreviewToggle",
    "MdPreviewOpen",
    "MdPreviewClose",
    "MdPreviewToc",
    "MdPreviewRefresh",
    "MdPreviewImages",
    "MdPreviewMathMode",
    "MdPreviewTableBorders",
  },
  keys = {
    { "<leader>mp", "<cmd>MdPreview<cr>", desc = "Markdown live preview" },
    { "<leader>mt", "<cmd>MdPreviewToc<cr>", desc = "Markdown TOC" },
    { "<leader>mi", "<cmd>MdPreviewImages<cr>", desc = "Markdown inline images" },
    { "<leader>mb", "<cmd>MdPreviewTableBorders<cr>", desc = "Markdown table row borders" },
  },
  opts = {
    split = "right", -- "right" | "left" | "below"
    page_width = nil, -- e.g. 90 to center prose in wide panes
    debounce_ms = 50,
    sync_scroll = true,
    treesitter_code = true,
    auto_detect_renderers = true,
    images = true, -- inline local images ![alt](path) on WezTerm / iTerm2 / Kitty / Ghostty
    image_max_rows = nil, -- nil = auto-fit preview window height, 0..1 = window ratio, or integer rows
    math_images = true, -- iTerm2 / Kitty / WezTerm / Ghostty inline PNG when matplotlib is available
    math_style = "compact", -- text fallback: "compact" (1-line ∑ⁿₖ₌₁) | "stacked" (3-line limits)
    table_row_separator = false, -- false | true | "auto" (thin ├─┼─┤ between rows; header always uses heavy ┝━┿━┥)
    code_renderers = {
      -- mermaid = { "termaid" },
      -- math = { "utftex" },
    },
  },
}
```

## Preview Window Keymaps

| Key | Action |
| --- | --- |
| `q` | Close preview |
| `<CR>` | Jump to corresponding source line in raw editor |
| `t` / `gO` | Open Table of Contents picker |
| `]]` / `[[` | Next / previous heading |
| `b` | Toggle horizontal borders between table rows |
| `i` | Toggle inline local images (`![alt](path)`) |
| `m` | Toggle graphical LaTeX math images vs 2D text |
| `r` | Force refresh (clears external renderer cache) |

## Testing

```bash
make test
```

## License

[MIT](LICENSE)
