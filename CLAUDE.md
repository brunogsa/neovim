# CLAUDE.md

This file provides context for Claude Code working with this Neovim configuration.

## What This Repo Is

Single-file Neovim configuration (`init.lua`) with a test suite. Part of a five-repo tooling stack (`unix-utils`, `oh-my-zsh`, `tmux`, `neovim`, `ghostty`).

Cross-platform (macOS + Debian/Ubuntu); `install.sh` handles platform branches.

## Git workflow

- Sole maintainer: commit directly to the default branch (`master`/`main`) — no feature branch or PR needed.
- This overrides the global "branch first" default, which exists for shared repos where others review changes.
- Commit on the default branch even when another branch (e.g. `test`) is checked out: switch to it first, and fast-forward it if it is behind the checked-out branch.
  - A fix committed to a side branch stays off the default branch until someone remembers to merge it.

## Editing Constraints

- **Keep it a single file.** Maintain `init.lua` as one giant file -- user preference.
- **Plugin manager is lazy.nvim.** Add new plugins as specs inside `require("lazy").setup({ ... })`.
- **Tree-sitter parsers via `romus204/tree-sitter-manager.nvim`** (replaces archived `nvim-treesitter/nvim-treesitter`).
  - Requires the `tree-sitter` CLI in PATH.
  - Parser list lives in the plugin's `ensure_installed` option.
  - Run `:TSManager` to install/update parsers interactively.
  - TS-based indent is not supported; built-in filetype indent is used instead.
- **Prefer modern lua plugins.** Avoid vimscript-only plugins unless no lua alternative exists.
- **Prefer native/plugin solutions.** Only use custom implementations when plugins don't work well (like `MermaidIndent`).

## Load-Bearing Custom Code

- **`MermaidIndent()` in `init.lua`** -- custom stack-based indenter for `.mmd` files.
  - Handles sequence diagrams, flowcharts, and state diagrams with proper nested-block tracking.
  - Kept despite `mermaid.vim` existing because that plugin doesn't handle nesting correctly.
  - If a better plugin emerges, re-evaluate.
- **Auto-reload via native `autoread` + `checktime`** -- works for all file types, not just `init.lua`. Keeps buffers in sync with files Claude Code edits externally.

## Testing

```bash
cd tests && ./agentic-nvim-autoformat-test.sh
```

Tests all supported formats (Markdown, XML, Mermaid variants). Run after any indent-related change.

## Performance Guard

After any change to `init.lua` (new plugin, changed lazy-load trigger, added autocmd), run the harness for a deterministic verdict (no eyeballing):

```bash
./perf-check.sh              # measure NVIM_TIME_TO_INTERACTIVE_MS vs the committed budget
./perf-check.sh --rebaseline # after an approved change: rewrite budget = min x2, then you commit it
```

Exit codes: `0` pass, `1` breach (regression past budget), `2` inconclusive (machine busy — re-run), `3` cannot-measure (broken config, or a hung/erroring startup).

The metric is **nvim's own `--startuptime` value** — init.lua + all lazy.nvim plugins reaching interactivity.
A breach means a new/heavier plugin, an eager load that should be lazy, or a costly startup autocmd.
Attribute it via the saved startuptime log or `:Lazy profile` inside nvim.

Measured on a **private tmux bench pane** (its own `-L` socket, a `-f /dev/null` PTY host) — your live nvim, tmux sessions, and shell are never touched.
The pane runs via `sh -c`, so neither `.tmux.conf` nor `.zshrc` contaminates the timing.

**Never run `nvim --startuptime` in Claude Code's own tmux pane** — nvim blocks on the terminal handshake there and the command hangs.
The harness sidesteps this by measuring only in a detached bench split; keep any manual timing on the same isolated `-L` socket pattern.

The guard deliberately covers **config/plugin load cost only** — it excludes terminal redraw / client-attach cost (environment-specific, not something init.lua can change).
A latency budget only isolates a component if the measurement isolates it.

Committed budget lives in `perf-budgets.env` at ~2x the measured baseline, so exit `0` guards only against regression past that generous margin, not smaller sub-2x creep.
Move it only via `--rebaseline` + a human commit.

Exit `3` right after an edit almost always means the edit broke startup (a blocking prompt or a Lua error) — investigate the change, not the machine.

## AI integration: `claudecode.nvim`

[coder/claudecode.nvim](https://github.com/coder/claudecode.nvim) gives VS Code-parity editable diffs: edit Claude's proposed change in the diff, then `:w` accepts (your edited version is what gets applied) or `:q` rejects.

Configured with `terminal = { provider = "none" }` because claude runs in a separate tmux pane, never inside neovim; this also avoids the otherwise-required `snacks.nvim` dependency.

**Multi-instance:** safe across parallel tmux tabs.

- Each neovim's lock file is tagged with its workspace folders, so per-project / per-worktree pairs disambiguate in the `/ide` picker.
- Pair a pane's claude to its neovim with `/ide` (or `claude --ide`).

**Why an IDE-socket plugin over a hook-based one:** a fail-closed `PreToolUse` hook can wedge the whole session.

- It blocks the very edits that would remove it, and hook changes reload only on Claude restart.
- claudecode.nvim installs no hook, so it cannot lock the session out.

**Diff-window soft wrap:** the plugin builds its diff with `:diffthis`, which force-resets `wrap` to off, so long lines run off-screen during review.

- An autocmd on the plugin's `ClaudeCodeDiffOpened` event re-enables `wrap` on both panes; the global `FilterWritePre` wrap-on-diff handler covers only external vimdiff, never `:diffthis`.
- The same event also drives the cursor-jump-to-first-change behavior; both are load-bearing customizations riding the plugin's `User` events.

**Full-screen 2-pane diff override:** when Claude edits a file not currently on screen, the plugin opens its original in a 3rd split, leaving the previous file beside the diff.

- A wrapper around the plugin's private `_create_diff_view_from_window` pre-loads the original into the target window, so the plugin's own reuse path fires and the diff fills the screen with just 2 panes.
- It mirrors the plugin's raw `buffer-name == old_file_path` equality check.
- On a plugin rewrite the override silently stops applying and the stock 3-pane layout returns -- it can never break the diff.
- This is intentional, not dead code: do not remove it as a stray monkey-patch.
