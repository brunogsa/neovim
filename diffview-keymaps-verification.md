# Manual verification: `<leader>td` / `<leader>tD` diffview keymaps

Date: 2026-07-29
Change: init.lua `sindrets/diffview.nvim` config block (~line 1662-1706).

## Background: why the design changed

The original design had `<leader>td` diff against a git rev (last-pushed
commit or branch-start commit) and `<leader>tD` diff against
`origin/<default>`. Both used `:DiffviewOpen <rev>`. In manual testing this
showed a bug: no untracked files, and staged+unstaged collapsed into a
single "Changes" section.

Root-caused to two fixed behaviors in the plugin itself, not to this
config:

- **Untracked files never show for any rev-comparison**, regardless of
  `-u`/`--untracked-files` or git config. Gate in
  `diffview/vcs/adapters/git/init.lua`, `GitAdapter:show_untracked`: an
  early `if opt.revs then ... return false end` short-circuits before the
  `-u` flag or `status.showUntrackedFiles` is ever consulted.
- **Staged vs. unstaged only splits into separate panel sections for the
  no-arg (index vs. working tree / "STAGE vs LOCAL") comparison.** In
  `diffview/scene/views/diff/render.lua` (~lines 166-188), `panel.files.working`
  renders as "Changes" and `panel.files.staged` as "Staged changes" --
  but a single-rev comparison puts everything in `working`, so a rev-diff
  is always one merged list.

Given that, the user's final decision was to **stop trying to make
rev-comparisons show untracked/split staged**, and instead pick the native
mode that already does both, for the keymap where that matters most
(reviewing your own uncommitted work):

- `<leader>td` -> bare `:DiffviewOpen` (no rev). Native untracked support
  and native Changes/Staged-changes split -- no workaround needed.
- `<leader>tD` -> took over the old `<leader>td`'s "since last push, or
  branch start if unpushed" rev-comparison logic. Accepted limitation: no
  untracked files, one merged "Changes" list.
- The old `<leader>tD` behavior (diff vs `origin/<default>`) was dropped
  as a keymap entirely -- run `:DiffviewOpen origin/main` (or
  `origin/master`) by hand when a from-the-beginning view is wanted.

## What changed (final)

- `<leader>td`: `:DiffviewOpen` with no arguments -- index vs. working
  tree. Shows untracked + unstaged + staged, with unstaged and staged
  visually separated into distinct file-panel sections. Right pane is the
  real working-tree file, directly editable/saveable.
- `<leader>tD`: diffs working tree vs the **last pushed commit** (`@{u}`,
  the upstream tracking ref). Falls back to the branch's starting commit
  (`merge-base HEAD <default>`) when there's no upstream yet (brand-new,
  never-pushed branch). Untracked files won't appear and staged/unstaged
  render as one list (plugin limitation above, accepted).
- No auto-fetch (explicit user decision): `<leader>tD`'s fallback relies on
  locally known remote state; a stale `origin/*` ref means running
  `git fetch` first.

## Method

Syntax-checked via `nvim --headless -c "lua loadfile('init.lua')"` (exit 0)
and `./perf-check.sh` (pass: 114ms vs 220ms budget -- config-only change,
no new plugin/autocmd, so no regression expected or seen).

Confirmed `git config --get status.showUntrackedFiles` is unset (exit 1)
in this repo, so the default (`normal`) applies and bare `:DiffviewOpen`
shows untracked files as expected -- ruling out a config override that
would silently defeat the `<leader>td` fix.

Confirmed no orphaned helpers after the swap -- `get_upstream_ref`,
`get_base_branch`, `get_branch_start_commit`, `get_repo_root` are each
still called from a keymap body, and `get_origin_ref` (no longer called
directly by any keymap) is still used internally by
`get_branch_start_commit`.

Since driving the interactive Diffview UI headlessly isn't practical, the
underlying git plumbing each `<leader>tD` helper function shells out to was
verified in a disposable scratch repo (bare `origin` + clone), covering
two real scenarios:

**Scenario A -- branch with upstream, plus an unpushed local commit:**
- Pushed `feature-a` once, then added 1 more commit + an unstaged edit + an
  untracked file (no further push).
- `git rev-parse --abbrev-ref --symbolic-full-name @{u}` -> `origin/feature-a`
  (this is what `get_upstream_ref()` returns).
- `git status -sb` confirmed exactly 1 ahead-commit + 1 modified + 1
  untracked -- i.e. `DiffviewOpen origin/feature-a` would show precisely the
  round of work not yet pushed, nothing already-reviewed (untracked file
  itself won't render, per the plugin limitation, but is present in the
  working tree the same way it would be for review by other means).

**Scenario B -- branch with no upstream configured:**
- `git rev-parse --abbrev-ref --symbolic-full-name @{u}` -> fails
  (`fatal: no upstream configured`), confirming `get_upstream_ref()` returns
  `nil` and the code falls through to the branch-start fallback.
- `git symbolic-ref --short refs/remotes/origin/HEAD` also absent in the
  scratch repo -> `get_base_branch()` correctly falls through to the local
  `main`/`master` existence check (found `main`).
- `get_origin_ref("main")` -> `origin/main` exists -> used in preference to
  local `main`.
- `git merge-base HEAD origin/main` resolved to the true common-ancestor SHA
  (verified equal to `origin/main`'s own SHA in this repo), confirming
  `get_branch_start_commit()` picks the right starting point.

## Not re-verified (unchanged behavior)

The git-ref-resolution logic itself (Scenarios A/B above) is unchanged
code -- only its keymap assignment moved from `<leader>td` to
`<leader>tD`. Bare `:DiffviewOpen`'s untracked-files and
Changes/Staged-changes-split behavior is native, pre-existing
`diffview.nvim` behavior (confirmed by reading `render.lua` and the
absence of the untracked-files gate for the no-rev case), not new code
this change introduces.

## Result

`<leader>td` and `<leader>tD` behave as intended for both scenarios
covered above. The interactive keypress itself (opening Diffview,
confirming the file panel layout, editing in the right pane) has not been
driven end-to-end in this environment and should be confirmed once by the
user.
