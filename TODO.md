# Editor TODO

Open work for the Neovim and Vim configuration, plus the decisions behind it.
List only work that isn't finished. Remove an item once it's done and verified;
`README.md` describes what the editors do, and git history keeps the rest.

## Decisions

- Neovim 0.11+ is the main editor (`nvim/`), installed via `install.sh`.
- Vim is a basic fallback (`vim/vimrc`). It has no IDE features. Its plugins are
  `copilot.vim`, `vim-polyglot`, and `editorconfig-vim`, cloned into
  `~/.vim/pack/plugins/start`.
- `install.sh` always replaces `~/.vim` and `~/.config/nvim`.
- Indentation: 4 spaces globally. YAML and Helm use 2. Makefiles and Go keep
  tabs. A project's `.editorconfig` always overrides these defaults.
- Line-length ruler: in the first column past `.editorconfig`'s
  `max_line_length` (none when it's `off`), otherwise past 120, in every file
  type. Neovim's own `.editorconfig` support supplies the value;
  editorconfig-vim's indicator is off so only one place sets the ruler.
- `rg` and `fzf` are system packages. `install.sh` warns when they're missing; it
  doesn't install them.
- No language servers. Diagnostics come from `nvim-lint` running installed linters on open, save, and leaving insert mode. Formatting comes from `conform.nvim`.
- Copilot starts when a file opens, not on `InsertEnter`, so it's signed in and attached before the first edit. It's on in every file type except `help`.
- Buffers close through mini.bufremove, never plain `:bdelete`, so closing a tab doesn't close its window.
- Git hunk keys live under `,g`. `,h` stays the horizontal split.
- Keymaps only come from plugins that do real work. Keybinding-only wrappers are
  not added.
- Plugins update automatically and silently, once a day, instead of asking on
  every start. The updated `lazy-lock.json` lands in the repo through the
  symlink and gets committed like any other change.
- Markdown and Mermaid preview opens in the browser (live-preview.nvim), not
  inside the terminal. CLI viewers like glow don't render Mermaid, and terminal
  images through tmux (snacks.nvim plus `mmdc`) are fragile and need Chromium.
- The preview uses Mermaid 12.4.1 instead of live-preview.nvim's bundled 11.3,
  which can't parse architecture labels with quotes, dots or line breaks, or
  `align`. The pinned file is downloaded once (checksum checked) to
  `~/.local/share/nvim/live-preview-mermaid/` and served in place of the bundled
  one, so the plugin's git checkout stays clean. Once the plugin bundles 12.4.1
  or newer, loading it raises an error saying to delete the override.
- yamlfmt runs with `retain_line_breaks_single`, so blank lines between YAML
  blocks survive (runs of them collapse to one). The flag would override a
  project's yamlfmt config, so it is left off when one is found above the file.
- No formatter for Jinja. djlint only formats HTML templates; on save it
  re-indented Jinja templates of YAML and config files by `{% %}` nesting and
  broke them.
- Quotes only auto-close when the rest of the line is blank, so quoting
  existing text types a single quote. Brackets keep mini.pairs' default.

## Open work

Nothing open.
