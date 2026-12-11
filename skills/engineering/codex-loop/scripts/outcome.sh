#!/usr/bin/env bash
set -euo pipefail

# Validates fixer dispositions and computes the machine-readable outcome.json.
#
# usage:
#   outcome.sh check RUN_DIR ROUND           validate dispositions-N.json against round-N.json
#   outcome.sh write RUN_DIR [--stop REASON] write outcome.json and print a compact summary
#   outcome.sh RUN_DIR [--stop REASON]       shorthand for `write`
#
# --stop reasons: stalemate, thrash, budget, review-failed, baseline-drift, invalid-dispositions
#
# outcome values:
#   clean    — last valid round has no unresolved fixes, questions, gaps, or early stop
#   open     — fixes await verification, review gaps remain, no valid review exists, or early stop
#   escalate — authority-boundary questions remain (takes precedence), or stalemate/thrash

fail() {
  echo "outcome: $*" >&2
  exit 1
}

action="write"
case "${1:-}" in
  check) action=check; shift ;;
  write) action=write; shift ;;
esac

run="${1:-}"
[[ -n "$run" && -d "$run" ]] || fail "usage: outcome.sh <check RUN_DIR ROUND | write RUN_DIR [--stop REASON]>"
run="$(cd "$run" && pwd)"
shift

if [[ "$action" == check ]]; then
  n="${1:-}"
  [[ "$n" =~ ^[1-9][0-9]*$ ]] || fail "usage: outcome.sh check RUN_DIR ROUND"
  findings="$run/round-$n.json"
  disp="$run/dispositions-$n.json"
  [[ -s "$findings" ]] || fail "missing $findings"
  jq -se '
    length == 1
    and (.[0].dispositions | type == "array")
    and ((.[0].questions // []) | type == "array")
    and all(.[0].dispositions[]; type == "object" and (.id | type == "string") and (.disposition | type == "string") and (.note | type == "string" and (gsub("^\\s+|\\s+$"; "") | length) > 0))
    and all((.[0].questions // [])[]; type == "object" and (.id | type == "string") and (.question | type == "string" and (gsub("^\\s+|\\s+$"; "") | length) > 0))
  ' "$disp" > /dev/null 2>&1 \
    || fail "$disp must be one {dispositions: [{id, disposition, note}], questions: [{id, question}]} JSON object with non-empty notes/questions"

  errors="$(jq -r --arg n "$n" --slurpfile f "$findings" '
    ["fixed", "rejected", "outside-review", "follow-up", "user-deferred"] as $allowed
    | [$f[0].findings[].id] as $want
    | ([.dispositions[].id] + [(.questions // [])[].id]) as $got
    | (.dispositions[] | select(.disposition | IN($allowed[]) | not)
        | "\(.id): disposition \(.disposition | tojson) is not one of \($allowed | join(", "))"),
      ($want - $got | .[] | "\(.): no disposition or question"),
      ($got - $want | unique | .[] | "\(.): not a finding of round \($n)"),
      ($got | group_by(.) | map(select(length > 1)[0]) | .[] | "\(.): more than one disposition or question")
  ' "$disp")"

  if [[ -n "$errors" ]]; then
    echo "outcome: dispositions for round $n invalid:" >&2
    sed 's/^/  - /' <<< "$errors" >&2
    exit 1
  fi
  echo "outcome: round $n dispositions valid"
  exit 0
fi

stop=""
if [[ "${1:-}" == --stop ]]; then
  [[ $# -eq 2 ]] || fail "usage: outcome.sh write RUN_DIR [--stop REASON]"
  stop="${2:-}"
  case "$stop" in
    stalemate|thrash|budget|review-failed|baseline-drift|invalid-dispositions) ;;
    *) fail "invalid --stop reason: $stop" ;;
  esac
elif [[ $# -gt 0 ]]; then
  fail "unknown argument: $1"
fi

model_alias="$(cat "$run/model" 2> /dev/null || echo unknown)"
case "$model_alias" in
  sol) model=gpt-6.2-sol ;;
  astra) model=gpt-6.3-astra ;;
  *) model="$model_alias" ;;
esac
level="$(cat "$run/review-level" 2> /dev/null || echo unknown)"

last=0
for f in "$run"/round-*.valid; do
  [[ -e "$f" ]] || continue
  k="${f##*/round-}"; k="${k%.valid}"
  [[ "$k" =~ ^[1-9][0-9]*$ ]] || continue
  (( k > last )) && last="$k"
done

empty_round='{"verdict":"clean","summary":"","findings":[],"gaps":[]}'
rl="$empty_round"; (( last > 0 )) && rl="$(cat "$run/round-$last.json")"

gap_entries=()
for ((k = 1; k <= last; k++)); do
  [[ -e "$run/round-$k.valid" && -s "$run/round-$k.json" ]] || continue
  gap_entries+=("$(jq '.gaps // []' "$run/round-$k.json")")
done
if (( ${#gap_entries[@]} == 0 )); then
  all_gaps='[]'
else
  all_gaps="$(printf '%s\n' "${gap_entries[@]}" | jq -s 'add | unique')"
fi

# Never read a rejected dispositions file: its findings remain open and its questions don't escalate.
rejected_file=""
[[ "$stop" == invalid-dispositions ]] && rejected_file="$run/dispositions-$last.json"

dl='{"dispositions":[],"questions":[]}'
if (( last > 0 )) && [[ -s "$run/dispositions-$last.json" && "$run/dispositions-$last.json" != "$rejected_file" ]]; then
  jq -e 'type == "object" and (.dispositions | type == "array")' "$run/dispositions-$last.json" > /dev/null 2>&1 \
    || fail "invalid JSON in $run/dispositions-$last.json; run outcome.sh check or pass --stop invalid-dispositions"
  dl="$(cat "$run/dispositions-$last.json")"
fi

follow_entries=()
for ((k = 1; k <= last; k++)); do
  df="$run/dispositions-$k.json"
  rf="$run/round-$k.json"
  [[ -e "$run/round-$k.valid" && -s "$df" && -s "$rf" && "$df" != "$rejected_file" ]] || continue
  follow_entries+=("$(jq -n --argjson r "$k" --slurpfile rf "$rf" --slurpfile df "$df" '
    ($rf[0].findings | map({key: .id, value: .}) | from_entries) as $fm
    | [$df[0].dispositions[] | select(.disposition == "follow-up") | ($fm[.id] // {}) as $f | {
        id: "R\($r)-\(.id)", file: ($f.file // ""), line: ($f.line // 0),
        title: ($f.title // ""), note: .note
      }]')")
done
if (( ${#follow_entries[@]} == 0 )); then
  follow_ups='[]'
else
  follow_ups="$(printf '%s\n' "${follow_entries[@]}" | jq -s 'add')"
fi

jq -n \
  --argjson last "$last" --arg stop "$stop" --arg model "$model" --arg level "$level" \
  --argjson all_gaps "$all_gaps" --argjson rl "$rl" --argjson dl "$dl" --argjson follow "$follow_ups" '
  ($dl.dispositions | map({key: .id, value: .}) | from_entries) as $dm
  | (($dl.questions // []) | map({key: .id, value: .}) | from_entries) as $qm
  | ($rl.findings | map(
      . as $f
      | if $qm[$f.id] then
          {id: "R\($last)-\($f.id)", severity: $f.severity, file: $f.file, line: $f.line, title: $f.title,
           state: "authority-question", detail: $qm[$f.id].question,
           next_action: "Requires human decision on the authority boundary."}
        elif ($dm[$f.id] | not) then
          {id: "R\($last)-\($f.id)", severity: $f.severity, file: $f.file, line: $f.line, title: $f.title,
           state: "no-disposition", detail: $f.issue,
           next_action: "Triage and record a disposition for this finding."}
        elif $dm[$f.id].disposition == "fixed" then
          {id: "R\($last)-\($f.id)", severity: $f.severity, file: $f.file, line: $f.line, title: $f.title,
           state: "fix-unverified", detail: $dm[$f.id].note,
           next_action: "Verify the applied fix in a follow-up review or tie-breaker."}
        elif $dm[$f.id].disposition == "rejected" and ($stop == "stalemate" or $stop == "thrash") then
          {id: "R\($last)-\($f.id)", severity: $f.severity, file: $f.file, line: $f.line, title: $f.title,
           state: (if $stop == "stalemate" then "contested-rejection" else "thrash" end),
           detail: $f.issue, rebuttal: $dm[$f.id].note,
           next_action: (if $stop == "stalemate" then "Resolve disagreement between reviewer evidence and fixer rebuttal."
                         else "Reassess root invariant or resolve repeated repair failures." end)}
        elif $dm[$f.id].disposition == "rejected" and $stop == "budget" and $f.severity == "high" then
          {id: "R\($last)-\($f.id)", severity: $f.severity, file: $f.file, line: $f.line, title: $f.title,
           state: "rejection-unverified", detail: $f.issue, rebuttal: $dm[$f.id].note,
           next_action: "Verify the high-severity rejection in a follow-up review or tie-breaker."}
        elif $dm[$f.id].disposition == "follow-up" and $stop == "thrash" and ($f.repeat_of // "") != "" then
          {id: "R\($last)-\($f.id)", severity: $f.severity, file: $f.file, line: $f.line, title: $f.title,
           state: "thrash", detail: $f.issue, rebuttal: $dm[$f.id].note,
           next_action: "Reassess root invariant or resolve repeated repair failures."}
        elif ($dm[$f.id].disposition | IN("rejected", "outside-review", "follow-up", "user-deferred") | not) then
          {id: "R\($last)-\($f.id)", severity: $f.severity, file: $f.file, line: $f.line, title: $f.title,
           state: "invalid-disposition", detail: $dm[$f.id].disposition,
           next_action: "Replace with a valid disposition."}
        else empty end
    )) as $finding_open
  | ($all_gaps | map({
      id: "GAP", severity: "high", file: "", line: 0, title: "Incomplete review coverage",
      state: "coverage-gap", detail: ., next_action: "Re-run review once the coverage blocker is resolved."
    })) as $gap_open
  | ($finding_open + $gap_open) as $still_open
  | (($dl.questions // []) | map(. as $q | ($rl.findings | map(select(.id == $q.id))[0] // {}) as $f | {
      id: "R\($last)-\($q.id)", file: ($f.file // ""), line: ($f.line // 0),
      title: ($f.title // ""), question: $q.question
    })) as $questions
  | {
      outcome: (
        if ($questions | length) > 0 or ($stop | IN("stalemate", "thrash")) then "escalate"
        elif $last == 0 or $stop != "" or ($still_open | length) > 0 then "open"
        else "clean" end),
      stop_reason: (
        if ($questions | length) > 0 then null
        elif $stop != "" then $stop
        else null end),
      model: $model,
      level: $level,
      rounds: $last,
      still_open: $still_open,
      questions: $questions,
      follow_ups: $follow
    }' > "$run/outcome.json"

jq -r '"outcome=\(.outcome) model=\(.model) level=\(.level) rounds=\(.rounds)\(if .stop_reason != null then " stop=\(.stop_reason)" else "" end) still_open=\(.still_open | length) questions=\(.questions | length) follow_ups=\(.follow_ups | length)"' "$run/outcome.json"
