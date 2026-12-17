# CLAUDE.md

This repo is a single-file Neovim configuration (`init.lua`) with a test suite. It is part of a five-repo tooling stack (`unix-utils`, `oh-my-zsh`, `tmux`, `neovim`, `ghostty`).

It supports macOS and Debian/Ubuntu, and `install.sh` handles the platform branches.

## Committing

- [Instruction] Commit directly to the default branch (`master`/`main`), with no feature branch or PR, overriding the global "branch first" default.
  - [Why] This is a sole-maintainer repo, so a branch and PR add a review step no one else performs.

- [Instruction] When another branch (e.g. `test`) is checked out, switch to the default branch before committing, fast-forwarding it first if it is behind the checked-out branch.
  - [Why] A fix committed to a side branch stays off the default branch until someone remembers to merge it.

## Editing init.lua

- [Instruction] Keep the whole configuration in the single `init.lua` file.
  - [Why] The user prefers one file; splitting it into modules undoes a deliberate layout choice.

- [Instruction] Add each new plugin as a spec inside `require("lazy").setup({ ... })`.
  - [Why] lazy.nvim is the plugin manager, so a plugin loaded any other way escapes its lazy-loading and `:Lazy profile`.

- [Instruction] Prefer a modern Lua plugin, using a vimscript-only plugin only when no Lua alternative exists.
  - [Why] Lua plugins configure in the same `init.lua` idiom and load faster, which the startup budget measures.

- [Instruction] Prefer a native feature or plugin, writing a custom implementation only when the plugins don't work well, as with `MermaidIndent`.
  - [Why] Custom code is maintenance the user owns alone, while a plugin's fixes arrive for free.

## Tree-sitter

Parsers come from `romus204/tree-sitter-manager.nvim`, which replaces the archived `nvim-treesitter/nvim-treesitter`. It needs the `tree-sitter` CLI in PATH, and `:TSManager` installs or updates parsers interactively.

TS-based indent is not supported, so the built-in filetype indent is used instead.

- [Instruction] Add or remove a parser in the plugin's `ensure_installed` option.
  - [Why] `auto_install` is off, so a parser listed nowhere else never installs on a fresh machine.

- [Instruction] Never add a tree-sitter indent setting.
  - [Why] The manager does not support TS-based indent, so such a setting silently does nothing and indent stays the filetype default.

## Load-bearing custom code

Auto-reload uses native `autoread` plus `checktime`, so it works for every file type, not just `init.lua`, and keeps buffers in sync with files Claude Code edits externally.

`MermaidIndent()` in `init.lua` is a custom stack-based indenter for `.mmd` files. It handles sequence diagrams, flowcharts, and state diagrams with nested-block tracking.

- [Instruction] Keep `MermaidIndent()` rather than switching to `mermaid.vim`.
  - [Why] `mermaid.vim` does not handle nested blocks correctly, so switching breaks indentation inside `alt`, `loop` and subgraph blocks.

- [Instruction] Re-evaluate `MermaidIndent()` when a better mermaid indent plugin emerges.
  - [Why] The custom code exists only because no plugin nests correctly, so a working plugin removes code the user maintains alone.

## Testing and performance

```bash
cd tests && ./agentic-nvim-autoformat-test.sh
```

The test script covers every supported format (Markdown, XML, Mermaid variants).

```bash
./perf-check.sh              # measure NVIM_TIME_TO_INTERACTIVE_MS vs the committed budget
./perf-check.sh --rebaseline # after an approved change: rewrite budget = min x2, then you commit it
```

`perf-check.sh` exits `0` on pass, `1` on a breach (regression past budget), `2` when inconclusive (machine busy, re-run), and `3` when it cannot measure (broken config, or a hung or erroring startup).

The metric is nvim's own `--startuptime` value: `init.lua` plus all lazy.nvim plugins reaching interactivity. It covers config and plugin load cost only, excluding terminal redraw and client-attach cost, which are environment-specific and outside what `init.lua` can change.

It measures on a private tmux bench pane with its own `-L` socket and a `-f /dev/null` PTY host, run via `sh -c`, so your live nvim, tmux sessions and shell are untouched and neither `.tmux.conf` nor `.zshrc` contaminates the timing.

The committed budget lives in `perf-budgets.env` at about 2x the measured baseline, so exit `0` guards only against regression past that margin, not smaller sub-2x creep.

- [Instruction] Run `tests/agentic-nvim-autoformat-test.sh` after any indent-related change.
  - [Why] Indent logic like `MermaidIndent()` breaks on nested blocks no single manual check exercises.

- [Instruction] Run `./perf-check.sh` after any change to `init.lua`, such as a new plugin, a changed lazy-load trigger or an added autocmd, and act on its exit code rather than eyeballing timings.
  - [Why] Startup regressions creep in unnoticed, and only the harness gives a deterministic verdict.

- [Instruction] On a breach, attribute the cost through the saved startuptime log or `:Lazy profile` inside nvim.
  - [Why] A breach means a new or heavier plugin, an eager load that should be lazy, or a costly startup autocmd, and the profile names which.

- [Instruction] On exit `3` right after an edit, investigate the edit (a blocking prompt or a Lua error) before suspecting the machine.
  - [Why] Exit 3 almost always means the edit broke startup, so retrying on the machine's account wastes runs.

- [Instruction] Move the budget only via `./perf-check.sh --rebaseline` followed by a human commit.
  - [Why] A hand-raised budget hides the regression the guard exists to catch.

- [Instruction] Never run `nvim --startuptime` in Claude Code's own tmux pane; keep any manual timing on the same isolated `-L` socket pattern the harness uses.
  - [Why] nvim blocks on the terminal handshake there, so the command hangs the session.
