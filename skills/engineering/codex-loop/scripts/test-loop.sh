#!/usr/bin/env bash
set -euo pipefail

# Consolidated regression test suite for codex-loop scripts (snapshot.sh, run-codex.sh, outcome.sh).
scripts="$(cd "$(dirname "$0")" && pwd)"
scratch="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/codex-loop-test.XXXXXX")" && pwd)"
trap 'rm -rf "$scratch"' EXIT

pass=0
fail() { echo "FAIL: $*" >&2; exit 1; }
assert_eq() {
  local got="$1" want="$2" msg="$3"
  [[ "$got" == "$want" ]] || fail "$msg (got '$got', want '$want')"
}
ok() { pass=$((pass + 1)); echo "ok $pass - $1"; }

make_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  git -C "$dir" config user.email "test@example.com"
  git -C "$dir" config user.name "Test"
  printf 'line1\nline2\n' > "$dir/app.txt"
  git -C "$dir" add app.txt
  git -C "$dir" commit -q -m "init"
}

init_run() {
  local run="$1" repo="$2" model="${3:-sol}" level="${4:-high}" budget="${5:-3}" base="${6:-}"
  mkdir -p "$run"
  printf '%s\n' "$repo" > "$run/repo"
  printf '%s\n' "$model" > "$run/model"
  printf '%s\n' "$level" > "$run/review-level"
  printf '%s\n' "$budget" > "$run/budget"
  if [[ -n "$base" ]]; then
    bash "$scripts/snapshot.sh" init "$run" "$base" > /dev/null
  else
    bash "$scripts/snapshot.sh" init "$run" > /dev/null
  fi
}

# Fake codex stub controlled via CODEX_STUB_MODE and CODEX_STUB_ARGS_LOG
stub_bin="$scratch/bin"
mkdir -p "$stub_bin"
cat > "$stub_bin/codex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
out=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
  if [[ "${args[$i]}" == "-o" ]]; then
    out="${args[$((i + 1))]}"
  fi
done
[[ -n "${CODEX_STUB_ARGS_LOG:-}" ]] && printf '%s\n' "$*" > "$CODEX_STUB_ARGS_LOG"
cat > /dev/null  # drain stdin prompt

case "${CODEX_STUB_MODE:-clean}" in
  clean)
    cat > "$out" <<'JSON'
{"verdict":"clean","summary":"All clear.","findings":[],"gaps":[]}
JSON
    ;;
  finding-r1-repeat)
    cat > "$out" <<'JSON'
{"verdict":"findings","summary":"One issue.","findings":[{"id":"F1","severity":"high","file":"app.txt","line":2,"title":"Null deref","issue":"Trigger breaks","fix":"Guard null","repeat_of":"R4-F2"}],"gaps":[]}
JSON
    ;;
  bad-verdict)
    cat > "$out" <<'JSON'
{"verdict":"clean","summary":"Contradiction.","findings":[{"id":"F1","severity":"low","file":"app.txt","line":1,"title":"Oops","issue":"x","fix":"y","repeat_of":""}],"gaps":[]}
JSON
    ;;
  exit-fail)
    echo "simulated auth failure" >&2
    exit 1
    ;;
  slow-clean)
    sleep 2
    cat > "$out" <<'JSON'
{"verdict":"clean","summary":"Done after delay.","findings":[],"gaps":[]}
JSON
    ;;
  hang)
    exec sleep 60
    ;;
  incomplete-gap)
    cat > "$out" <<'JSON'
{"verdict":"incomplete","summary":"Blocked.","findings":[],"gaps":["review.diff unreadable"]}
JSON
    ;;
esac
EOF
chmod +x "$stub_bin/codex"
export PATH="$stub_bin:$PATH"
export CODEX_LOOP_POLL_SECS=1

# --- 1. snapshot.sh tests ---
repo1="$scratch/repo1"
make_repo "$repo1"

run_empty="$scratch/run-empty"
mkdir -p "$run_empty"
printf '%s\n' "$repo1" > "$run_empty/repo"
set +e
bash "$scripts/snapshot.sh" init "$run_empty" > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "4" "clean tree should exit 4"
ok "snapshot: clean tree exits 4"

printf 'line1\nchanged\n' > "$repo1/app.txt"
printf 'new-v1\n' > "$repo1/untracked.txt"
run1="$scratch/run1"
init_run "$run1" "$repo1" sol high 2
grep -q "untracked.txt" "$run1/untracked.txt" || fail "untracked.txt not listed"
grep -q "new-v1" "$run1/review.diff" || fail "untracked content missing from review.diff"
[[ -z "$(git -C "$repo1" diff --cached --name-only)" ]] || fail "snapshot modified real git index"
ok "snapshot: captures tracked + untracked without touching real index"

printf 'new-v2\n' > "$repo1/untracked.txt"
bash "$scripts/snapshot.sh" take "$run1" 1 > /dev/null
grep -q "+new-v2" "$run1/fixes-latest-1.diff" || fail "untracked edit missing from fixes-latest"
grep -q "+new-v2" "$run1/fixes-cumulative-1.diff" || fail "untracked edit missing from fixes-cumulative"
ok "snapshot: tracks edits to untracked files across fix snapshots"

# --- 2. run-codex.sh tests ---
printf '## Review brief\n\nFocus on null checks.\n' > "$run1/brief.md"
args_log="$scratch/args1.txt"
CODEX_STUB_MODE=finding-r1-repeat CODEX_STUB_ARGS_LOG="$args_log" \
  bash "$scripts/run-codex.sh" "$run1" 1 30 > /dev/null
[[ -f "$run1/round-1.valid" ]] || fail "round-1.valid missing"
grep -q -- "-m gpt-6.2-sol" "$args_log" || fail "sol model mapping missing"
grep -q -- "-s read-only" "$args_log" || fail "read-only sandbox missing"
grep -q "Focus on null checks." "$run1/prompt-1.md" || fail "brief.md not appended"
ok "run-codex: maps sol, passes read-only, allows advisory repeat_of on round 1"

# Astra mapping + bad verdict + retry archiving
repo2="$scratch/repo2"
make_repo "$repo2"
printf 'edit\n' >> "$repo2/app.txt"
run2="$scratch/run2"
init_run "$run2" "$repo2" astra medium 1
args_log2="$scratch/args2.txt"
set +e
CODEX_STUB_MODE=bad-verdict CODEX_STUB_ARGS_LOG="$args_log2" \
  bash "$scripts/run-codex.sh" "$run2" 1 30 > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "1" "contradictory verdict should fail with exit 1"
[[ ! -e "$run2/round-1.valid" ]] || fail "invalid round must not write .valid"
grep -q -- "-m gpt-6.3-astra" "$args_log2" || fail "astra model mapping missing"

CODEX_STUB_MODE=clean bash "$scripts/run-codex.sh" --retry "$run2" 1 30 > /dev/null
[[ -f "$run2/round-1-attempt-1.json" ]] || fail "retry did not archive prior attempt"
[[ -f "$run2/round-1.valid" ]] || fail "retry did not mark round valid"
ok "run-codex: maps astra, rejects contradictory JSON, archives stale attempt on --retry"

# Exit 75 + overlap protection + --wait continuation
repo3="$scratch/repo3"
make_repo "$repo3"
printf 'edit\n' >> "$repo3/app.txt"
run3="$scratch/run3"
init_run "$run3" "$repo3" sol high 2
set +e
CODEX_STUB_MODE=slow-clean bash "$scripts/run-codex.sh" "$run3" 1 1 > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "75" "slow run should exit 75"
set +e
CODEX_STUB_MODE=slow-clean bash "$scripts/run-codex.sh" "$run3" 1 5 > /dev/null 2>&1
rc_overlap=$?
set -e
assert_eq "$rc_overlap" "1" "overlapping launch while active must fail"
bash "$scripts/run-codex.sh" --wait "$run3" 1 10 > /dev/null
[[ -f "$run3/round-1.valid" ]] || fail "--wait did not finalize valid round"
ok "run-codex: exit 75, blocks overlapping launch, completes on --wait"

# Watchdog exit 124
repo4="$scratch/repo4"
make_repo "$repo4"
printf 'edit\n' >> "$repo4/app.txt"
run4="$scratch/run4"
init_run "$run4" "$repo4" sol high 2
set +e
CODEX_LOOP_WATCHDOG_SECS=1 CODEX_STUB_MODE=hang bash "$scripts/run-codex.sh" "$run4" 1 15 > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "124" "watchdog expiry should exit 124"
assert_eq "$(cat "$run4/round-1.exit")" "124" "watchdog exit file should record 124"
ok "run-codex: watchdog terminates hung codex with exit 124"

# Budget gate (exit 3), --extend, round 2 cumulative history & 0-byte fix diff, baseline drift (exit 2)
cat > "$run1/dispositions-1.json" <<'JSON'
{"round":1,"dispositions":[{"id":"F1","disposition":"rejected","note":"Guarded upstream at line 1."}],"questions":[],"checks":[]}
JSON
bash "$scripts/outcome.sh" check "$run1" 1 > /dev/null
# Make round 1 fix snapshot zero-byte to test rejection-only round 2 verification
git -C "$repo1" checkout -- app.txt
rm -f "$run1/fixes-latest-1.diff" "$run1/fixes-cumulative-1.diff" "$run1/snap-1"
printf 'line1\nchanged\n' > "$repo1/app.txt"
printf 'new-v1\n' > "$repo1/untracked.txt"
bash "$scripts/snapshot.sh" take "$run1" 1 > /dev/null
[[ ! -s "$run1/fixes-latest-1.diff" ]] || fail "expected empty fixes-latest-1.diff for rejection-only round"

CODEX_STUB_MODE=clean bash "$scripts/run-codex.sh" "$run1" 2 30 > /dev/null
[[ -s "$run1/history-2.json" ]] || fail "history-2.json not generated"
grep -q "Guarded upstream at line 1." "$run1/history-2.json" || fail "history-2.json missing prior rejection"
grep -q "history-2.json" "$run1/prompt-2.md" || fail "prompt-2.md missing history reference"
ok "run-codex: builds cumulative history-2.json and supports empty fix diff on rejection-only round"

set +e
CODEX_STUB_MODE=clean bash "$scripts/run-codex.sh" "$run1" 3 30 > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "3" "exceeding budget should exit 3"
bash "$scripts/run-codex.sh" --extend "$run1" 1 > /dev/null
assert_eq "$(cat "$run1/budget")" "3" "--extend should raise budget to 3"
ok "run-codex: enforces budget gate (exit 3) and atomic --extend"

# Baseline drift detection
git -C "$repo1" add app.txt
git -C "$repo1" commit -q -m "drift"
set +e
CODEX_STUB_MODE=clean bash "$scripts/run-codex.sh" "$run1" 3 30 > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "2" "HEAD movement should exit 2 (baseline-drift)"
ok "run-codex: detects baseline drift (exit 2)"

# --- 3. outcome.sh tests ---
# Clean after Round 2 clean
bash "$scripts/outcome.sh" write "$run1" > /dev/null
assert_eq "$(jq -r '.outcome' "$run1/outcome.json")" "clean" "clean round 2 should yield clean"
assert_eq "$(jq -r '.stop_reason' "$run1/outcome.json")" "null" "clean stop_reason should be null"
assert_eq "$(jq -r '.model' "$run1/outcome.json")" "gpt-6.2-sol" "outcome model should map sol"
ok "outcome: clean run produces clean outcome with null stop_reason"

# Dispositions validation errors
run5="$scratch/run5"
make_repo "$scratch/repo5"
printf 'x\n' >> "$scratch/repo5/app.txt"
init_run "$run5" "$scratch/repo5" sol high 3
CODEX_STUB_MODE=finding-r1-repeat bash "$scripts/run-codex.sh" "$run5" 1 30 > /dev/null

# Duplicate across dispositions + questions
cat > "$run5/dispositions-1.json" <<'JSON'
{"round":1,"dispositions":[{"id":"F1","disposition":"fixed","note":"fixed"}],"questions":[{"id":"F1","question":"ask?"}]}
JSON
set +e
bash "$scripts/outcome.sh" check "$run5" 1 > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "1" "duplicate F1 in dispositions and questions should fail check"

# Empty note rejected
cat > "$run5/dispositions-1.json" <<'JSON'
{"round":1,"dispositions":[{"id":"F1","disposition":"fixed","note":"   "}],"questions":[]}
JSON
set +e
bash "$scripts/outcome.sh" check "$run5" 1 > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "1" "blank note should fail check"
ok "outcome check: rejects duplicate IDs and empty notes"

# Budget stop with unverified fix -> open + still_open fix-unverified
cat > "$run5/dispositions-1.json" <<'JSON'
{"round":1,"dispositions":[{"id":"F1","disposition":"fixed","note":"Added null guard"}],"questions":[]}
JSON
bash "$scripts/outcome.sh" check "$run5" 1 > /dev/null
bash "$scripts/outcome.sh" write "$run5" --stop budget > /dev/null
assert_eq "$(jq -r '.outcome' "$run5/outcome.json")" "open" "budget stop should be open"
assert_eq "$(jq -r '.stop_reason' "$run5/outcome.json")" "budget" "stop_reason should be budget"
assert_eq "$(jq -r '.still_open[0].state' "$run5/outcome.json")" "fix-unverified" "fixed item should be fix-unverified"
ok "outcome: budget stop records fix-unverified in still_open"

# Stalemate with rejected finding -> escalate + NON-EMPTY still_open (fixes latent stalemate bug!)
cat > "$run5/dispositions-1.json" <<'JSON'
{"round":1,"dispositions":[{"id":"F1","disposition":"rejected","note":"Upstream guarantees non-null"}],"questions":[]}
JSON
bash "$scripts/outcome.sh" write "$run5" --stop stalemate > /dev/null
assert_eq "$(jq -r '.outcome' "$run5/outcome.json")" "escalate" "stalemate should escalate"
assert_eq "$(jq -r '.stop_reason' "$run5/outcome.json")" "stalemate" "stop_reason should be stalemate"
assert_eq "$(jq -r '.still_open | length' "$run5/outcome.json")" "1" "stalemate still_open must be non-empty"
assert_eq "$(jq -r '.still_open[0].state' "$run5/outcome.json")" "contested-rejection" "state should be contested-rejection"
assert_eq "$(jq -r '.still_open[0].rebuttal' "$run5/outcome.json")" "Upstream guarantees non-null" "rebuttal preserved"
ok "outcome: stalemate populates still_open with contested-rejection and rebuttal"

# Authority question takes precedence over --stop stalemate (stop_reason becomes null)
cat > "$run5/dispositions-1.json" <<'JSON'
{"round":1,"dispositions":[],"questions":[{"id":"F1","question":"Should we relax validation?"}]}
JSON
bash "$scripts/outcome.sh" check "$run5" 1 > /dev/null
bash "$scripts/outcome.sh" write "$run5" --stop stalemate > /dev/null
assert_eq "$(jq -r '.outcome' "$run5/outcome.json")" "escalate" "question should escalate"
assert_eq "$(jq -r '.stop_reason' "$run5/outcome.json")" "null" "authority question must clear tie-breaker stop_reason"
assert_eq "$(jq -r '.questions | length' "$run5/outcome.json")" "1" "questions populated"
ok "outcome: authority-boundary question takes precedence over tie-breaker stop_reason"

# Invalid dispositions must not read corrupt file or escalate its questions
printf '{broken json' > "$run5/dispositions-1.json"
bash "$scripts/outcome.sh" write "$run5" --stop invalid-dispositions > /dev/null
assert_eq "$(jq -r '.outcome' "$run5/outcome.json")" "open" "invalid-dispositions should be open"
assert_eq "$(jq -r '.still_open[0].state' "$run5/outcome.json")" "no-disposition" "ignored corrupt dispositions leaves finding no-disposition"
ok "outcome: invalid-dispositions ignores malformed dispositions file"

# Material coverage gap prevents clean
run6="$scratch/run6"
make_repo "$scratch/repo6"
printf 'x\n' >> "$scratch/repo6/app.txt"
init_run "$run6" "$scratch/repo6" sol high 2
CODEX_STUB_MODE=incomplete-gap bash "$scripts/run-codex.sh" "$run6" 1 30 > /dev/null
bash "$scripts/outcome.sh" write "$run6" > /dev/null
assert_eq "$(jq -r '.outcome' "$run6/outcome.json")" "open" "coverage gap must prevent clean"
assert_eq "$(jq -r '.still_open[0].state' "$run6/outcome.json")" "coverage-gap" "gap recorded in still_open"
ok "outcome: material coverage gap prevents clean and records coverage-gap"

# Thrash with repeated follow-up still populates still_open AND follow_ups
cat > "$run5/dispositions-1.json" <<'JSON'
{"round":1,"dispositions":[{"id":"F1","disposition":"follow-up","note":"Needs schema redesign in next phase"}],"questions":[]}
JSON
bash "$scripts/outcome.sh" check "$run5" 1 > /dev/null
bash "$scripts/outcome.sh" write "$run5" --stop thrash > /dev/null
assert_eq "$(jq -r '.outcome' "$run5/outcome.json")" "escalate" "thrash should escalate"
assert_eq "$(jq -r '.stop_reason' "$run5/outcome.json")" "thrash" "stop_reason should be thrash"
assert_eq "$(jq -r '.still_open[0].state' "$run5/outcome.json")" "thrash" "thrash records repeated finding in still_open"
assert_eq "$(jq -r '.follow_ups | length' "$run5/outcome.json")" "1" "follow_ups recorded"
ok "outcome: thrash populates still_open and aggregates follow_ups"

# Budget stop with high-severity rejected finding -> open + rejection-unverified in still_open
cat > "$run5/dispositions-1.json" <<'JSON'
{"round":1,"dispositions":[{"id":"F1","disposition":"rejected","note":"Upstream guarantees non-null"}],"questions":[]}
JSON
bash "$scripts/outcome.sh" check "$run5" 1 > /dev/null
bash "$scripts/outcome.sh" write "$run5" --stop budget > /dev/null
assert_eq "$(jq -r '.outcome' "$run5/outcome.json")" "open" "budget stop on high rejection should be open"
assert_eq "$(jq -r '.still_open[0].state' "$run5/outcome.json")" "rejection-unverified" "high rejection on budget stop must appear in still_open"
ok "outcome: budget stop preserves unverified high-severity rejection in still_open"

# Malformed dispositions without --stop invalid-dispositions fails loudly
printf '{broken' > "$run5/dispositions-1.json"
set +e
bash "$scripts/outcome.sh" write "$run5" > /dev/null 2>&1
rc=$?
set -e
assert_eq "$rc" "1" "malformed dispositions without --stop invalid-dispositions must fail"
ok "outcome: rejects malformed dispositions unless --stop invalid-dispositions"

echo "ALL $pass TESTS PASSED"
