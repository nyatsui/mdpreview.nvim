# mdpreview.nvim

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
  - GitHub Alerts (`> [!NOTE]`, `TIP`, `IMPORTANT`, `WARNING`, `CAUTION`), blockquotes, nested lists, task checkboxes (`☐` / `☑`), images, inline bold/italic/strike/code/links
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
  },
  keys = {
    { "<leader>mp", "<cmd>MdPreview<cr>", desc = "Markdown live preview" },
    { "<leader>mt", "<cmd>MdPreviewToc<cr>", desc = "Markdown TOC" },
  },
  opts = {
    split = "right", -- "right" | "left" | "below"
    page_width = nil, -- e.g. 90 to center prose in wide panes
    debounce_ms = 50,
    sync_scroll = true,
    treesitter_code = true,
    auto_detect_renderers = true,
    math_images = true, -- iTerm2 / Kitty / WezTerm / Ghostty inline PNG when matplotlib is available
    math_style = "compact", -- text fallback: "compact" (1-line ∑ⁿₖ₌₁) | "stacked" (3-line limits)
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
| `r` | Force refresh (clears external renderer cache) |

## Testing

```bash
make test
```

## オイラーの公式
オイラーの公式は以下のように与えられる。

$$ e^{i x} = \cos{x} + i \sin{x} $$

##  $ \varepsilon - \delta $ 論法
任意の $ \varepsilon > 0 $ についてある $ \delta > 0 $ が存在して、任意の $ x \in \mathbb{R} $ に対して $ 0 < |x - a| < \delta $ ならば $ |f(x) - f(a)| < \varepsilon $ を満たすとき $ f(x) $ は $ a $ で連続であるという。


**The Cauchy-Schwarz Inequality**
```math
\left( \sum_{k=1}^n a_k b_k \right)^2 \leq \left( \sum_{k=1}^n a_k^2 \right) \left( \sum_{k=1}^n b_k^2 \right)
```
