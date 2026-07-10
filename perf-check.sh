#!/usr/bin/env zsh
# perf-check.sh -- NVIM_TIME_TO_INTERACTIVE_MS latency ratchet for the neovim repo.
#
# Measures REAL-TUI nvim startup (init.lua + all lazy.nvim plugins) against a
# committed budget and returns a deterministic exit code so an AI session can
# verify an init.lua change without human judgment.
#
#   ./perf-check.sh                 # measure, verdict vs perf-budgets.env
#   ./perf-check.sh --rebaseline    # rewrite budget = min x2 (human commits)
#   ./perf-check.sh --budget-file P # verdict against an alternate budget file
#
# Exit codes: 0 pass | 1 breach | 2 inconclusive (machine busy) | 3 cannot-measure.
#
# The metric is nvim's OWN --startuptime value (already milliseconds), read from
# the last "--- NVIM STARTED ---" line, measured inside a real tmux bench pane so
# the TUI init path runs -- a headless `nvim --headless` skips UI setup and reports
# a different, lower number. tmux here is only a PTY host (started with -f /dev/null,
# so no .tmux.conf/plugins/continuum); the pane command bypasses the login shell
# (tmux runs it via `sh -c`), so neither .tmux.conf nor .zshrc contaminate the timing.
#
# The block between "BEGIN SHARED HELPERS" and "END SHARED HELPERS" is copied
# VERBATIM from ~/oh-my-zsh/perf-check.sh (also in ~/tmux/perf-check.sh). Edit all
# three together -- it is write-once code kept self-contained on purpose so each
# repo stays independently clonable (see the repo CLAUDE.md Performance Guard).

emulate -L zsh
setopt extended_glob      # `##`/`[[:space:]]#` closures in the budget parser need it
zmodload zsh/datetime
zmodload zsh/zselect 2>/dev/null

# ============================================================================
# BEGIN SHARED HELPERS  (verbatim across oh-my-zsh / tmux / neovim)
# ============================================================================

WARMUP=2          # discarded runs that prime caches before timing
TIMED=10          # timed runs; min-of-N is the noise-robust estimator
COLD_TIMED=3      # cold-start runs (no warmup; each deliberately cold)
DEADLINE_S=15     # per-run handshake timeout -- the check can never hang
MAX_BUDGET_MS=600000   # a >10min budget is a typo; also caps the integer math

typeset -gA BUDGET     # metric -> committed budget (ms), filled by _perf_parse_budgets

# Sleep MS milliseconds without spawning a process (poll cadence, not timed).
_perf_sleep_ms() { zselect -t $(( ${1:-50} / 10 )) 2>/dev/null; (( $? <= 1 )) || command sleep 0.$(printf '%03d' ${1:-50}); }

# Round a float ms value to the nearest integer.
_perf_round() { printf '%.0f' "$1"; }

# Round x up to the next multiple of 10 (integer input).
_perf_ceil10() { print -r -- $(( ( ${1} + 9 ) / 10 * 10 )); }

# Dirty spread when median > min x 1.25 (integer-only: median*100 > min*125).
_perf_dirty() { (( ${2} * 100 > ${1} * 125 )); }

# min + median of the sample list (float ms args) -> "MIN MEDIAN" floats on stdout.
_perf_stats() {
  print -l -- "$@" | perl -e '
    my @v = sort { $a <=> $b } map { chomp; $_ + 0 } grep { /\S/ } <STDIN>;
    exit 1 unless @v;
    my $n = @v;
    my $med = $n % 2 ? $v[int($n/2)] : ($v[$n/2 - 1] + $v[$n/2]) / 2;
    printf "%.3f %.3f\n", $v[0], $med;
  '
}

# Parse + strict-validate a KEY=<int ms> budget file. $1 file, $2 space-separated
# known keys. Populates BUDGET. Exits 3 on any problem, having measured nothing.
_perf_parse_budgets() {
  local file="$1" known=" $2 " line key val n=0
  if [[ ! -f "$file" ]]; then
    print -u2 -- "cannot-measure: no budget file at $file"
    print -u2 -- "  run ./perf-check.sh --rebaseline to generate it, then commit it."
    exit 3
  fi
  BUDGET=()
  local trimmed
  while IFS= read -r line || [[ -n "$line" ]]; do
    (( n++ ))
    line="${line%$'\r'}"                        # tolerate CRLF
    trimmed="${line##[[:space:]]#}"             # strip leading whitespace
    trimmed="${trimmed%%[[:space:]]#}"          # strip trailing whitespace (hand-edited budget files)
    [[ -z "$trimmed" ]] && continue             # blank line
    [[ "$trimmed" == '#'* ]] && continue        # comment line
    if [[ "$trimmed" != [A-Z_]##=[0-9]## ]]; then
      print -u2 -- "cannot-measure: malformed budget line $n: '$line' (want KEY=<integer ms>)"
      exit 3
    fi
    key="${trimmed%%=*}"; val="${trimmed#*=}"
    if [[ " $known " != *" $key "* ]]; then
      print -u2 -- "cannot-measure: unknown metric key on line $n: '$key'"
      exit 3
    fi
    if [[ -n "${BUDGET[$key]:-}" ]]; then
      print -u2 -- "cannot-measure: duplicate key on line $n: '$key'"
      exit 3
    fi
    if (( val < 1 || val > MAX_BUDGET_MS )); then
      print -u2 -- "cannot-measure: out-of-range budget on line $n: '$val' (1..$MAX_BUDGET_MS)"
      exit 3
    fi
    BUDGET[$key]="$val"
  done < "$file"
  for key in ${=2}; do
    if [[ -z "${BUDGET[$key]:-}" ]]; then
      print -u2 -- "cannot-measure: budget file has no entry for $key"
      exit 3
    fi
  done
}

# Best-effort kill of leftover perf-bench-* tmux servers whose owner PID is dead.
# Safe no-op where no such sockets exist (e.g. the oh-my-zsh script never spawns
# one). Only touches perf-bench-* sockets -- never the user's default server.
_perf_sweep_dead_bench_sockets() {
  local dir="${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)" sock base pid
  [[ -d "$dir" ]] || return 0
  for sock in "$dir"/perf-bench-*(N); do
    base="${sock:t}"; pid="${base#perf-bench-}"
    [[ "$pid" == <-> ]] || continue
    kill -0 "$pid" 2>/dev/null && continue     # owner still alive; leave it
    tmux -L "${sock:t}" kill-server 2>/dev/null
    rm -f "$sock"                              # kill-server leaves the empty socket file; drop it too
  done
}

# ============================================================================
# END SHARED HELPERS
# ============================================================================

# ---- repo-specific: metric + sandbox + diagnosis ---------------------------

SCRIPT_DIR="${0:A:h}"
BUDGET_FILE="$SCRIPT_DIR/perf-budgets.env"
BUDGETED_METRIC="NVIM_TIME_TO_INTERACTIVE_MS"
CONFIG_NAME="init.lua"
DIAGNOSIS="inspect the saved startuptime log for the slowest sourced files, or run ':Lazy profile' inside nvim, to attribute the regression."

# Persistent copy of the last startuptime log on a cannot-measure -- survives the
# EXIT-trap cleanup of $W so the human can inspect a broken startup by hand.
FAIL_LOG="${TMPDIR:-/tmp}/perf-nvim-startuptime-fail.log"

W=$(mktemp -d "${TMPDIR:-/tmp}/perf-nvim.XXXXXX")
SOCK="perf-bench-$$"      # numeric PID suffix so the dead-PID sweep can reclaim it
# kill-server leaves the now-empty socket FILE on disk; rm it too so runs don't
# litter the tmux socket dir. The shared sweep only reaps LIVE dead-PID servers.
cleanup() {
  tmux -L "$SOCK" kill-server 2>/dev/null
  rm -f "${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)/$SOCK"
  rm -rf "$W"
}
trap cleanup EXIT INT TERM

preflight() {
  local miss=()
  command -v tmux >/dev/null 2>&1 || miss+=("tmux")
  command -v nvim >/dev/null 2>&1 || miss+=("nvim")
  command -v perl >/dev/null 2>&1 || miss+=("perl")
  if (( ${#miss} )); then
    print -u2 -- "cannot-measure: missing required binary: ${(j:, :)miss}"
    exit 3
  fi
}

# Fixed parent-scope paths reused per run. _nvim_tti_once runs inside $(...) (a
# subshell), so it cannot export a path back via a global -- but the FILES it writes
# persist, so the parent inspects these known paths after a failure to classify it.
LOG_PATH="$W/nvim-startuptime.log"   # nvim --startuptime target
DONE_PATH="$W/nvim.done"             # completion sentinel written after nvim exits

# One TUI startup measurement -> echoes nvim's self-reported ms, or returns 1.
# Splits a detached bench pane running nvim; tmux runs the command via `sh -c`, so
# NO login shell / .zshrc is sourced. nvim's --startuptime log is written
# progressively and modern nvim emits TWO "--- NVIM STARTED ---" sections (embedded
# server + UI client), so reading it mid-write can catch the early ~4ms section.
# The pane writes a sentinel ONLY after nvim exits (+qa!), which flushes the whole
# log -- we parse the LAST STARTED line's first field (already ms) only once the
# sentinel exists, so the value is always the complete UI-client time. A hung nvim
# (blocking prompt / wedged plugin) writes no sentinel and is bounded by DEADLINE_S.
_nvim_tti_once() {
  rm -f "$LOG_PATH" "$DONE_PATH"
  # Paths are quoted inside the sh -c payload so a TMPDIR containing a space
  # doesn't split the --startuptime arg or the redirect target.
  # Return 2 (not 1) on a split-window launch failure so measure() can tell a
  # failed pane launch apart from a real nvim startup timeout.
  tmux -L "$SOCK" split-window -d "nvim --startuptime \"$LOG_PATH\" +qa! >/dev/null 2>&1; echo done > \"$DONE_PATH\"" 2>/dev/null || return 2
  local deadline=$(( EPOCHREALTIME + DEADLINE_S ))
  while (( EPOCHREALTIME < deadline )); do
    [[ -s "$DONE_PATH" ]] && break              # nvim fully exited -> log complete & flushed
    _perf_sleep_ms 50
  done
  [[ -s "$DONE_PATH" ]] || return 1             # true timeout: nvim never exited
  local val=$(awk '/--- NVIM STARTED ---/{v=$1} END{if(v!="")print v}' "$LOG_PATH")
  [[ "$val" == <->.<-> ]] || return 1           # exited but wrote no valid STARTED line
  print -r -- "$val"; return 0
}

# Fill SAMPLES with TIMED TUI-startup values on one bench server; MEASURE_ERR set on failure.
# On failure, classify by inspecting the on-disk sentinel: present => nvim exited but
# wrote no usable log (config error); absent => nvim never exited (hang / blocking prompt).
measure() {
  typeset -ga SAMPLES=(); MEASURE_ERR=""
  # -f /dev/null: a bare PTY host, zero .tmux.conf/plugins/continuum contamination.
  tmux -f /dev/null -L "$SOCK" new-session -d -x 200 -y 50 2>/dev/null || { MEASURE_ERR="server-start-failed"; return 1; }
  local i ms
  for (( i = 1; i <= WARMUP + TIMED; i++ )); do
    ms=$(_nvim_tti_once); local rc=$?
    if (( rc != 0 )); then
      if (( rc == 2 )); then MEASURE_ERR="launch-failed"          # pane never launched nvim
      elif [[ -s "$DONE_PATH" ]]; then MEASURE_ERR="no-started-line"  # exited, bad log
      else MEASURE_ERR="startuptime-timeout"; fi                  # never exited (hang)
      cp "$LOG_PATH" "$FAIL_LOG" 2>/dev/null
      tmux -L "$SOCK" kill-server 2>/dev/null; return 1
    fi
    (( i > WARMUP )) && SAMPLES+=("$ms")
  done
  tmux -L "$SOCK" kill-server 2>/dev/null
}

# ---- shared verdict / output / rebaseline glue (single budgeted metric) -----

emit_breach_help() { print -- "  regression: min ${1}ms exceeds budget ${2}ms. $DIAGNOSIS"; }
emit_busy_help()   { print -- "  inconclusive: machine busy (median ${1}ms > min ${2}ms x1.25). Re-run on a quiet machine."; }
emit_measure_fail(){
  case "$MEASURE_ERR" in
    server-start-failed)
      print -- "  cannot-measure: the tmux bench server (PTY host) failed to start -- unusual; re-run." ;;
    launch-failed)
      print -- "  cannot-measure: the tmux bench pane (split-window) failed to launch nvim -- unusual; re-run." ;;
    no-started-line)
      print -- "  cannot-measure: nvim exited without writing a '--- NVIM STARTED ---' line."
      print -- "  the startuptime log was saved to $FAIL_LOG. if this followed an $CONFIG_NAME edit,"
      print -- "  that edit likely errored during startup -- open nvim, read the error, then investigate." ;;
    *)  # startuptime-timeout: nvim never exited within the deadline
      print -- "  cannot-measure: nvim did not finish startup within ${DEADLINE_S}s (never exited)."
      print -- "  the partial startuptime log was saved to $FAIL_LOG. a blocking prompt or a hung plugin"
      print -- "  during startup is the usual cause -- if this followed an $CONFIG_NAME edit, investigate it." ;;
  esac
}

run_check() {
  _perf_parse_budgets "$BUDGET_FILE" "$BUDGETED_METRIC"
  local budget=${BUDGET[$BUDGETED_METRIC]}
  measure
  if [[ -n "$MEASURE_ERR" ]]; then
    emit_measure_fail
    print -- "RESULT: error $BUDGETED_METRIC reason=$MEASURE_ERR budget=${budget}ms runs=0"
    exit 3
  fi
  local st=(${=$(_perf_stats "${SAMPLES[@]}")})   # -> (min median) floats
  local min_ms=$(_perf_round ${st[1]}) med_ms=$(_perf_round ${st[2]})
  local verdict rc
  if (( min_ms <= budget )); then
    verdict=pass; rc=0
    print -- "  ok: min ${min_ms}ms within budget ${budget}ms (median ${med_ms}ms)."
  elif _perf_dirty $min_ms $med_ms; then
    verdict=inconclusive; rc=2; emit_busy_help $med_ms $min_ms
  else
    verdict=breach; rc=1; emit_breach_help $min_ms $budget
  fi
  print -- "RESULT: $verdict $BUDGETED_METRIC=${min_ms}ms budget=${budget}ms runs=$TIMED"
  exit $rc
}

run_rebaseline() {
  measure
  if [[ -n "$MEASURE_ERR" ]]; then
    emit_measure_fail
    print -- "RESULT: error $BUDGETED_METRIC reason=$MEASURE_ERR"
    exit 3
  fi
  local st=(${=$(_perf_stats "${SAMPLES[@]}")})   # -> (min median) floats
  local min_ms=$(_perf_round ${st[1]}) med_ms=$(_perf_round ${st[2]})
  if _perf_dirty $min_ms $med_ms; then
    print -- "  refusing to rebaseline on a dirty spread (median ${med_ms}ms > min ${min_ms}ms x1.25)."
    print -- "  a busy machine would bake noise into the committed ratchet -- re-run when quiet."
    print -- "RESULT: inconclusive $BUDGETED_METRIC=${min_ms}ms runs=$TIMED"
    exit 2
  fi
  local new=$(_perf_ceil10 $(( min_ms * 2 ))) old=""
  # Read the prior value directly (do NOT reuse _perf_parse_budgets: it exits 3
  # on a malformed/absent file, but rebaseline must overwrite one regardless).
  [[ -f "$BUDGET_FILE" ]] && old=$(perl -ne "print \$1 if /^${BUDGETED_METRIC}=(\\d+)/" "$BUDGET_FILE" 2>/dev/null)
  {
    print -- "# Committed latency budgets (milliseconds). One KEY=<integer ms> per line."
    print -- "# Generated by ./perf-check.sh --rebaseline: budget = measured min x2, rounded up to 10ms."
    print -- "# Move only via --rebaseline + a human commit. See CLAUDE.md Performance Guard."
    print -- "$BUDGETED_METRIC=$new"
  } > "$BUDGET_FILE"
  if [[ -n "$old" && "$old" != 0 ]]; then                   # skip the percent delta when old is absent or a 0 placeholder (div-by-zero)
    print -- "  $BUDGETED_METRIC: ${old}ms -> ${new}ms ($(( (new - old) * 100 / old ))% ) from min ${min_ms}ms."
  else
    print -- "  $BUDGETED_METRIC: (new) -> ${new}ms from min ${min_ms}ms."
  fi
  print -- "  wrote $BUDGET_FILE (uncommitted) -- review the diff and commit."
  exit 0
}

# ---- main (verbatim across oh-my-zsh / tmux / neovim -- edit all three) -----
# Byte-identical in all three harnesses but OUTSIDE the shared-helpers markers,
# so the "edit all three together" contract extends here too -- a change to main
# must land in the other two copies or they silently drift.

main() {
  local mode=check
  while (( $# )); do
    case "$1" in
      --rebaseline)  mode=rebaseline; shift ;;
      --budget-file) BUDGET_FILE="$2"; shift 2 ;;
      -h|--help)     awk 'NR>1 && /^[^#]/{exit} NR>1{sub(/^# ?/,""); print}' "$0"; exit 0 ;;
      *) print -u2 -- "cannot-measure: unknown flag '$1'"; print -u2 -- "usage: ./perf-check.sh [--rebaseline] [--budget-file PATH]"; exit 3 ;;
    esac
  done
  preflight
  _perf_sweep_dead_bench_sockets
  [[ "$mode" == rebaseline ]] && run_rebaseline || run_check
}

main "$@"
