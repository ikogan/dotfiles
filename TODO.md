# Editor TODO

Living plan for the Neovim and Vim configuration. Keep this file current: check
items off as they're verified, and add new work or decisions as they come up.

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

## Neovim

### Done (written, not yet run end to end)

- [x] Config skeleton: `init.lua`, `lua/config/{options,keymaps,autocmds,filetypes,lazy}.lua`
- [x] lazy.nvim bootstrap with `lazy-lock.json` in the config directory
- [x] Colorscheme: molokai
- [x] Statusline: lualine
- [x] Buffer tabs: bufferline. `Tab`/`Shift-Tab` cycle; `Shift-t` opens a new buffer
- [x] File tree: neo-tree (`,n`), with git status. Opens automatically when the window is 120+ columns wide, and closes when it's narrower. `nvim <dir>` cds into the directory and opens the same tree. netrw is disabled, so there's one file tree. Closing the last editor window with `:q` also closes the tree and exits Neovim.
- [x] Keymap hints: which-key
- [x] Indent guides (`,ig`) and rainbow delimiters
- [x] Git signs and hunk actions: gitsigns (`]c`, `[c`, `,gp`, `,gP`, `,gs`, `,gr`, `,gb`, `,gd`). Clicking the gutter previews a hunk. Moved from `,h…` so `,h` (split) doesn't wait for `timeoutlen`.
- [x] Inline diff review: `,gi` toggles old lines as virtual lines, word diff, and line highlights for the whole buffer. `,gB` changes the diff base for all buffers (`HEAD`, a branch, or a commit; empty input goes back to the index).
- [x] Multi-file review: diffview.nvim (`,gv` open, `,gq` close, `,gh` file history, `:DiffviewOpen main...HEAD` for a branch), loaded on its commands and keys only
- [x] Git commands: vim-fugitive, loaded on `:G*` commands only
- [x] Fuzzy finder: fzf-lua (`,ff`, `,fg`, `,fb`, `,fr`, `,fh`)
- [x] Movement: flash (`s`)
- [x] Alignment: mini.align (`ga`), manual
- [x] Auto-pairs: mini.pairs. Not yet tested for overtype behavior; deferred by request
- [x] Trailing whitespace highlighting: mini.trailspace
- [x] Closing buffers: mini.bufremove for `,c`, the bufferline `x`, and right-click. The window stays open and shows another buffer, so the file tree never takes focus. Unsaved buffers ask before closing (bufferline's default was `bdelete!`, which discarded them).
- [x] Refresh: `,R` runs `checktime` and refreshes gitsigns, neo-tree, and diffview. neo-tree uses the libuv file watcher, so files added or deleted outside Neovim show up on their own.
- [x] EditorConfig: editorconfig-vim
- [x] Line-length ruler at `max_line_length` + 1 from `.editorconfig`, else 121; none for `off` and in special buffers (tree, help, terminal). Replaces the Python-only ruler at 79. Checked headless with a limit of 100, no `.editorconfig`, `off`, and buffer switches in one window.
- [x] Sessions: persistence.nvim, restores the project session when started with no arguments
- [x] Copilot ghost text: copilot.lua, loaded on `BufReadPost`/`BufNewFile` and enabled for every file type (including YAML, Markdown and git commits, which copilot.lua disables by default). `Tab` accepts (or inserts a tab when there's no suggestion). `Alt-]`/`Alt-[` cycle; `Ctrl-]` dismisses.
- [x] Completion menu: blink.cmp (path, snippets, buffer)
- [x] Automatic linting: nvim-lint runs shellcheck, ruff, luacheck, and hadolint on open, save, and leaving insert mode. Linters that aren't installed are skipped.
- [x] No LSP: language servers were dropped (pyright, bashls, yamlls, helm_ls, lua_ls, ruff server). They need project environments that containers don't have.
- [x] Treesitter (main branch): bash, gotmpl, helm, jinja, jinja_inline, lua, python, yaml, plus markdown and vim for the editor itself
- [x] Markdown preview: live-preview.nvim (`,mp` opens it in Zen for personal work, `,mw` in Edge (flatpak) for work, `,mq` stops it, `:LivePreview pick` via fzf-lua; plain `:LivePreview start` uses the last browser picked, or the system default). Renders Mermaid and KaTeX in the browser with sync scrolling. Pure Lua with bundled JS, so no Node build step. Loaded on its command and keys only.
- [x] Mermaid 12.4.1 override for the preview (`lua/config/live_preview_mermaid.lua`). Checked headless: the preview server serves the pinned file (checksum matches), other plugin files are untouched, and a plugin bundling 12.4.1 raises the error.
- [x] Formatting on save: conform.nvim (stylua, ruff_format, shfmt with 4 spaces, yamlfmt keeping single blank lines unless the project has its own yamlfmt config). `,cf` formats; `:FormatToggle` toggles save-formatting
- [x] Filetype detection: `*.gotmpl`/`*.tmpl` as gotmpl, `*.j2`/`*.jinja` as jinja, Helm `templates/*.yaml|tpl` under a `Chart.yaml` project as helm
- [x] Native mappings: `,h` `,v` splits; `C-hjkl` windows; `,z` `,q` `,x` `,w` `,c` buffers; `,e` open relative to current file; `,.` lcd; `,<space>` clear search; `,sh` terminal; visual `<`/`>`/`J`/`K`; W/Q abbreviations
- [x] Removed the `,o` open-on-GitHub command (no longer wanted)
- [x] Mouse and clipboard: `mouse=a`, `clipboard=unnamedplus`
- [x] Removed: tagbar, syntastic, vimshell, ctrlp, easymotion, tabular, airline, grep.vim, command-t, vimux, salt-vim, c.vim, latex-box, javascript/css/coloresque syntax plugins, and their mappings

### Pending

- [ ] Generate `nvim/lazy-lock.json` by running `nvim` or `install.sh` once, then commit it
- [ ] Confirm the treesitter parsers install (check `:checkhealth nvim-treesitter` and `helm` availability)
- [x] Removed djlint: it only formats HTML templates, and on save it re-indented Jinja templates of YAML and config files by `{% %}` nesting and broke them. Jinja files keep the `jinja` filetype for highlighting but have no formatter.
- [x] Quiet plugin updates on the host: missing plugins install at the `lazy-lock.json` versions, and plugins update at most once a day, both in the background with no prompt or Lazy window. A notification lists the plugins that changed. The timestamp lives in `~/.local/state/nvim/lazy-auto-update`; delete it to force an update on the next start. Skipped in containers and when no UI is attached. `install.sh` installs the pinned versions and parsers without updating.
- [x] Hyprland stays out of swap: `install.sh` sets `MemorySwapMax=0` and `MemoryMin=512M` on `wayland-wm@hyprland.desktop.service` when Hyprland is installed.
- [ ] Install the other formatters and linters on this machine: `stylua`, `shfmt`, `yamlfmt`, `ruff`, `shellcheck`
- [ ] Sign in to Copilot in Neovim (`:Copilot auth`) and in Vim (`:Copilot setup`)
- [ ] Verify the `s` flash mapping doesn't clash with a habit. It replaces the normal-mode `s` (substitute character).
- [ ] Test mini.pairs. Deferred by request. Remove or replace it if it overtypes closing characters.
- [ ] Run `:checkhealth` after the first real launch and fix what it reports

## Vim

- [x] Replace NeoBundle config with the basic `vim/vimrc`
- [x] Remove `vim/vimrc.local` and `vim/vimrc.local.bundles`
- [x] Copilot (`copilot.vim`), syntax (`vim-polyglot`), EditorConfig (`editorconfig-vim`) cloned by `install.sh`
- [x] Verify the Vim fallback starts cleanly (checked with `vim -Nu vim/vimrc`, before `install.sh` has run)
- [ ] Verify `:Copilot setup` works

## install.sh and docs

- [x] Remove the NeoBundle install steps and the old `rm -Rf "${HOME}/.vim/*"` (which never matched anything)
- [x] Replace `~/.vim` on every run, then install the Vim plugins
- [x] Link `nvim/` to `~/.config/nvim` and sync plugins headlessly
- [x] Warn when `nvim` is missing or older than 0.11
- [x] Warn when `rg`, `fzf`, `node`, formatters, or linters are missing. Nothing is installed automatically.
- [x] Update `README.md` with the editor setup
- [x] Install tree-sitter CLI v0.27.1 from `install.sh` and the devcontainer (same version). Needs a C compiler, which `install.sh` checks for.
- [x] Create `AGENTS.md` pointing to this file
- [x] `bash -n install.sh` passes
- [ ] `shellcheck install.sh`: not run, because the `dotfiles-lint` container isn't built (run `scripts/setup-lint.sh`)
