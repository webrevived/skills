#!/usr/bin/env bash
set -euo pipefail

# Detached Codex runner with prompt assembly, bounded wait, watchdog, and output validation.
#
# usage:
#   run-codex.sh RUN_DIR ROUND [MAX_WAIT_SECS]           launch round and wait (default 540s)
#   run-codex.sh --wait RUN_DIR ROUND [MAX_WAIT_SECS]    continue waiting on an active round
#   run-codex.sh --retry RUN_DIR ROUND [MAX_WAIT_SECS]   archive prior failed attempt and relaunch
#   run-codex.sh --extend RUN_DIR [DELTA]                increase round budget by DELTA (default 1)
#
# exit codes:
#   0   Codex succeeded and produced fresh, valid output (writes round-N.valid)
#   75  attempt still running after MAX_WAIT_SECS (call again with --wait)
#   3   round exceeds saved budget (budget gate)
#   2   baseline drift (HEAD or branch moved since snapshot init)
#   124 watchdog deadline reached
#   1   precondition, launch, execution, or output-validation failure

fail() {
  echo "run-codex: $*" >&2
  exit 1
}

is_pos_int() {
  [[ "${1:-}" =~ ^[1-9][0-9]*$ ]]
}

mode=launch
case "${1:-}" in
  --wait) mode=wait; shift ;;
  --retry) mode=retry; shift ;;
  --extend) mode=extend; shift ;;
  --runner) mode=runner; shift ;;
esac

skill_dir="$(cd "$(dirname "$0")/.." && pwd)"
scripts="$skill_dir/scripts"
refs="$skill_dir/references"

if [[ "$mode" == extend ]]; then
  [[ $# -ge 1 && $# -le 2 && -d "$1" ]] || fail "usage: run-codex.sh --extend RUN_DIR [DELTA]"
  run="$(cd "$1" && pwd)"
  delta="${2:-1}"
  is_pos_int "$delta" || fail "budget extension must be a positive integer: $delta"
  budget="$(cat "$run/budget" 2> /dev/null || true)"
  is_pos_int "$budget" || fail "invalid or missing budget in $run/budget"
  new_budget=$((budget + delta))
  tmp="$run/budget.tmp.$$"
  printf '%s\n' "$new_budget" > "$tmp"
  mv "$tmp" "$run/budget"
  echo "run-codex: budget extended to $new_budget"
  exit 0
fi

[[ $# -ge 2 && $# -le 3 && -d "$1" ]] || fail "usage: run-codex.sh [--wait|--retry] RUN_DIR ROUND [MAX_WAIT_SECS]"
run="$(cd "$1" && pwd)"
n="$2"
max_wait="${3:-540}"
is_pos_int "$n" || fail "round must be a positive integer: $n"
is_pos_int "$max_wait" || fail "max wait must be a positive integer: $max_wait"

poll_secs="${CODEX_LOOP_POLL_SECS:-5}"
is_pos_int "$poll_secs" || fail "CODEX_LOOP_POLL_SECS must be a positive integer"

level="$(cat "$run/review-level" 2> /dev/null || true)"
case "$level" in
  medium) deadline="${CODEX_LOOP_WATCHDOG_SECS:-$((45 * 60))}" ;;
  high) deadline="${CODEX_LOOP_WATCHDOG_SECS:-$((60 * 60))}" ;;
  *) fail "invalid saved review level: $level (expected medium or high)" ;;
esac

model_alias="$(cat "$run/model" 2> /dev/null || true)"
case "$model_alias" in
  sol) model=gpt-6.2-sol ;;
  astra) model=gpt-6.3-astra ;;
  *) fail "invalid saved model alias: $model_alias (expected sol or astra)" ;;
esac

prompt="$run/prompt-$n.md"
out="$run/round-$n.json"
log="$run/round-$n.log"
pid_file="$run/round-$n.pid"
exit_file="$run/round-$n.exit"
valid_file="$run/round-$n.valid"

pid_alive() {
  local pid
  pid="$(cat "$pid_file" 2> /dev/null || true)"
  [[ -n "$pid" ]] && kill -0 "$pid" 2> /dev/null
}

archive_attempt() {
  if compgen -G "$run/round-$n.*" > /dev/null; then
    local attempt=1 f
    while compgen -G "$run/round-$n-attempt-$attempt.*" > /dev/null; do attempt=$((attempt + 1)); done
    for f in "$run/round-$n".*; do
      mv "$f" "$run/round-$n-attempt-$attempt.${f##*/round-$n.}"
    done
  fi
}

build_history() {
  local prev=$((n - 1)) hist="$run/history-$n.json" tmp="$run/history-$n.tmp.$$" k entries=()
  for ((k = 1; k <= prev; k++)); do
    [[ -e "$run/round-$k.valid" && -s "$run/round-$k.json" && -s "$run/dispositions-$k.json" ]] || continue
    entries+=("$(jq -n --argjson r "$k" --slurpfile rf "$run/round-$k.json" --slurpfile df "$run/dispositions-$k.json" '
      ($df[0].dispositions | map({key: .id, value: .}) | from_entries) as $dm
      | ($df[0].questions // [] | map({key: .id, value: .}) | from_entries) as $qm
      | [$rf[0].findings[] | {
          round: $r, id: "R\($r)-\(.id)", severity, file, line, title, repeat_of,
          disposition: (if $dm[.id] then $dm[.id].disposition elif $qm[.id] then "question" else "none" end),
          note: (if $dm[.id] then $dm[.id].note elif $qm[.id] then $qm[.id].question else "" end)
        }]')")
  done
  if (( ${#entries[@]} == 0 )); then
    printf '[]\n' > "$tmp"
  else
    printf '%s\n' "${entries[@]}" | jq -s 'add' > "$tmp"
  fi
  mv "$tmp" "$hist"
}

assemble_prompt() {
  local prev=$((n - 1)) f
  for f in "$run/pins" "$run/snap-0" "$run/review.diff"; do
    [[ -s "$f" ]] || fail "missing $f; run snapshot.sh init first"
  done
  if (( n > 1 )); then
    for f in "$run/round-$prev.json" "$run/dispositions-$prev.json" "$run/snap-$prev"; do
      [[ -s "$f" ]] || fail "missing $f; complete round $prev before reviewing round $n"
    done
    for f in "$run/fixes-latest-$prev.diff" "$run/fixes-cumulative-$prev.diff"; do
      [[ -f "$f" ]] || fail "missing $f; run snapshot.sh take $run $prev first"
    done
    build_history
  fi

  {
    if (( n == 1 )); then
      cat "$refs/review-prompt.md"
      printf '\n## Review input\n\n- Diff file: %s\n- Base commit: %s\n- Reviewed tree (S0): %s\n' \
        "$run/review.diff" "$(sed -n 's/^base=//p' "$run/pins")" "$(cat "$run/snap-0")"
    else
      cat "$refs/re-review-prompt.md"
      printf '\n## Review input\n\n- Round: %s of %s\n- Prior findings: %s\n- Prior dispositions: %s\n- Cumulative disposition history (rounds 1-%s): %s\n' \
        "$n" "$budget" "$run/round-$prev.json" "$run/dispositions-$prev.json" "$prev" "$run/history-$n.json"
      printf -- '- Latest fixes (round %s): %s\n- Cumulative fixes since S0: %s\n- Original reviewed input: %s\n- Current tree (S%s): %s\n' \
        "$prev" "$run/fixes-latest-$prev.diff" "$run/fixes-cumulative-$prev.diff" "$run/review.diff" "$prev" "$(cat "$run/snap-$prev")"
    fi
    if [[ -s "$run/brief.md" ]]; then
      printf '\n'
      cat "$run/brief.md"
    fi
  } > "$prompt"
}

run_codex() {
  local pid status elapsed=0 _
  codex exec -C "$(cat "$run/repo")" -s read-only \
    -m "$model" \
    -c "model_reasoning_effort=\"$level\"" \
    -c "agents.default_subagent_reasoning_effort=\"$level\"" \
    -c memories.use_memories=false \
    --output-schema "$refs/findings.schema.json" \
    -o "$out" \
    - < "$prompt" > "$log" 2>&1 &
  pid=$!
  printf '%s\n' "$pid" > "$pid_file"

  while kill -0 "$pid" 2> /dev/null; do
    if (( elapsed >= deadline )); then
      echo "run-codex: watchdog deadline (${deadline}s) reached; terminating codex pid $pid" >> "$log"
      kill -TERM "$pid" 2> /dev/null || true
      for _ in $(seq 30); do kill -0 "$pid" 2> /dev/null || break; sleep 1; done
      kill -KILL "$pid" 2> /dev/null || true
      wait "$pid" 2> /dev/null || true
      printf '124\n' > "$exit_file"
      return
    fi
    sleep "$poll_secs"
    elapsed=$((elapsed + poll_secs))
  done

  set +e
  wait "$pid"
  status=$?
  set -e
  printf '%s\n' "$status" > "$exit_file"
}

validate_output() {
  local status errors=()
  status="$(cat "$exit_file" 2> /dev/null || echo missing)"
  if [[ "$status" == 124 ]]; then
    echo "run-codex: round $n timed out (watchdog exit 124)" >&2
    [[ -f "$log" ]] && { echo "--- log tail" >&2; tail -n 15 "$log" >&2; }
    exit 124
  fi
  if [[ "$status" != 0 ]]; then
    echo "run-codex: round $n failed (codex exit $status)" >&2
    [[ -f "$log" ]] && { echo "--- log tail" >&2; tail -n 15 "$log" >&2; }
    exit 1
  fi
  if ! jq -e 'type == "object"' "$out" > /dev/null 2>&1; then
    echo "run-codex: round $n produced missing or malformed JSON output" >&2
    [[ -f "$log" ]] && { echo "--- log tail" >&2; tail -n 15 "$log" >&2; }
    exit 1
  fi

  check() { jq -e "$1" "$out" > /dev/null 2>&1 || errors+=("$2"); }
  check '(.verdict | IN("clean", "findings", "incomplete")) and (.summary | type == "string") and (.findings | type == "array") and (.gaps | type == "array")' "missing required top-level fields"
  check '(.verdict == "incomplete") == ((.gaps | length) > 0)' "verdict=incomplete must match nonempty gaps"
  check '.verdict == "incomplete" or ((.verdict == "findings") == ((.findings | length) > 0))' "verdict contradicts findings"
  check '[.findings[].id] | (length == (unique | length)) and all(test("^F[1-9][0-9]*$"))' "finding ids must be unique F1..Fn"
  check 'all(.findings[]; (.severity | IN("high", "medium", "low")) and (.line | type == "number" and . >= 1 and . == floor) and (.file | type == "string") and (.title | type == "string") and (.issue | type == "string") and (.fix | type == "string"))' "malformed finding entry"
  check 'all(.gaps[]; type == "string")' "gaps entries must be strings"

  if (( ${#errors[@]} > 0 )); then
    echo "run-codex: round $n invalid output:" >&2
    printf '  - %s\n' "${errors[@]}" >&2
    [[ -f "$log" ]] && { echo "--- log tail" >&2; tail -n 15 "$log" >&2; }
    exit 1
  fi

  touch "$valid_file"
  jq -r --arg n "$n" '"run-codex: round \($n) valid (verdict=\(.verdict) findings=\(.findings | length) gaps=\(.gaps | length))"' "$out"
  exit 0
}

wait_for_round() {
  local waited=0 dead_checks=0 step
  until [[ -s "$exit_file" ]]; do
    if ! pid_alive; then
      dead_checks=$((dead_checks + 1))
      if (( dead_checks >= 4 )); then
        fail "codex runner for round $n died without recording an exit status"
      fi
    fi
    if (( waited >= max_wait )); then
      echo "run-codex: round $n still running after ${waited}s; call with --wait"
      exit 75
    fi
    step=$(( max_wait - waited < poll_secs ? max_wait - waited : poll_secs ))
    sleep "$step"
    waited=$((waited + step))
  done

  bash "$scripts/snapshot.sh" check "$run" > /dev/null || exit 2
  validate_output
}

if [[ "$mode" == runner ]]; then
  run_codex
  exit 0
fi

if [[ "$mode" == wait ]]; then
  [[ -s "$pid_file" || -s "$exit_file" ]] || fail "no launched attempt found for round $n"
  wait_for_round
fi

budget="$(cat "$run/budget" 2> /dev/null || true)"
is_pos_int "$budget" || fail "invalid or missing budget in $run/budget"
if (( n > budget )); then
  echo "run-codex: round $n exceeds budget $budget" >&2
  exit 3
fi

bash "$scripts/snapshot.sh" check "$run" > /dev/null || exit 2

if [[ "$mode" == launch ]]; then
  pid_alive && fail "round $n is already running; call with --wait"
  [[ ! -e "$valid_file" ]] || fail "round $n already succeeded"
  [[ ! -e "$exit_file" ]] || fail "round $n already attempted; use --retry to archive and relaunch"
else
  pid_alive && fail "cannot retry while round $n is still running; call with --wait"
  archive_attempt
fi

assemble_prompt

# Detach so the attempt outlives any tool timeout; confirm startup before waiting.
nohup bash "$0" --runner "$run" "$n" > /dev/null 2>&1 < /dev/null &
disown
for _ in $(seq 50); do
  if [[ -s "$pid_file" || -s "$exit_file" ]]; then
    wait_for_round
  fi
  sleep 0.2
done
fail "runner did not start within 10s"
