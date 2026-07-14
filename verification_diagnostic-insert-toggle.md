# Verification — InsertEnter/InsertLeave diagnostic crash fix

## Bug
`Error in InsertLeave/InsertEnter Autocommands for "*": Invalid buffer id: 7`
(`vim/diagnostic.lua:1356` in `once_buf_loaded`), on TS files.

## Root cause (verified against Neovim 0.12.2 source)
`vim.diagnostic.config({ virtual_text = ... })` at `init.lua:75-84` passes **no namespace**,
so it re-shows **every** buffer in the diagnostic cache (`diagnostic.lua:1338-1343`).
A stale buffer (id 7) left in the cache — common on TS files where `none-ls`/`eslint_d`
attach diagnostics to buffers that get wiped — makes the global re-show call
`nvim_create_autocmd({ buf = 7 })` on an invalid id in `once_buf_loaded` (`diagnostic.lua:1352-1364`),
which throws. Upstream bug: `once_buf_loaded` doesn't guard against invalid buffers.

## Fix
Wrap each `vim.diagnostic.config(...)` in `pcall`, then `pcall(vim.diagnostic.show, nil, 0)`.
- The config value is applied at `diagnostic.lua:1326-1330` **before** the crashing re-show loop,
  so `pcall` still sets it; only the stale-buffer re-render is swallowed.
- `show(nil, 0)` hits the concrete-bufnr branch (`diagnostic.lua:2371-2376`) that iterates only the
  **current** buffer's namespaces — never touches buffer 7 — restoring current-line virtual text
  regardless of where the aborted global loop stopped.

## What was verified
- `nvim --headless` loads `init.lua` clean, exit 0, no errors.
- `./perf-check.sh` → pass, 113ms within 220ms budget (10 runs).

## Not reproduced
The stale-buffer-7 cache state cannot be recreated deterministically (depends on runtime
buffer-wipe timing with LSP/none-ls attached). Fix is sound by construction: `pcall` wraps the
exact throwing call, and the current-buffer restore uses a code path that provably cannot reach
the invalid buffer.
