#!/bin/bash
set -euo pipefail

# Wraps `swift test`, logging the whole output and reading it the way this
# header says a run must be read: the exit status on its own line, never
# through a pipe, and the whole log rather than its tail. It also closes a
# gap that reading alone does not: `swift test
# --filter 'A|B|C'` where every alternative matches nothing prints `warning:
# No matching test cases were run` and this script fails on that too — but
# where only SOME alternatives match, it exits 0 with no warning at all
# (measured: `--filter 'EveryPointerArrivesTests|NoSuchTestsAtAll'`
# -> EXIT=0, zero warnings, "Executed 1 test"). A mistyped guard name in a
# family run is then silently not run. This script fails non-zero and names
# the alternative, on Gradle's `failOnNoMatchingTests` model. `swift test`
# itself ORs a repeated `--filter`, so every occurrence is read here too, in
# both the `--filter X` and `--filter=X` forms, and joined the same way.
#
# Reading a run: this script prints its own verdict last, on stdout; the log
# it names is a file, and its closing lines do not stand for that verdict. A
# run with no --filter closes each bundle with "Test Suite 'All tests' passed"
# or "failed" and, after the last bundle, prints Swift Testing's empty runs,
# each closing on a line that begins "✔ Test run with 0 tests in 0 suites
# passed"; a --filter run closes each
# bundle with "Test Suite 'Selected tests' passed" or "failed". The last
# bundle can close "passed" in a run whose earlier bundle failed, and an empty
# run's "passed" is about 0 tests: neither speaks for the suite. A summary
# line that also carries a skip count reads as zero failures under a shorter
# pattern, and a `--filter` whose alternatives match nothing, or match only
# in part, still exits 0; the runner counts each alternative against the
# cases that actually ran and fails, naming the one that ran none. Where a
# bare `swift test` log has to be read, take the status on its own line —
#   swift test > log 2>&1; echo "EXIT=$?"
# — and count
#   command grep -cE 'with ([0-9]+ tests? skipped and )?[1-9][0-9]* failures?' log
#   command grep -c 'warning: No matching test cases were run' log
# A filter that matches in part is invisible to both counts.
#
# The build checks imports: --explicit-target-dependency-import-check error
# refuses an import of a target outside the importing target's dependencies,
# direct or through another (ARCHITECTURE.md § The boundaries). It checks
# only a target that recompiles, so a rerun after a refusal is green, and the
# refusing run's last build line can still be "Build complete!" (measured on
# Swift 6.4, 26.10.2026): $STATUS is the verdict, not that line.
#
# Usage: Scripts/test.sh [swift test arguments...]
# Without a --filter every test class runs. A class gated on HELM_BENCH=1 keeps
# its body skipped, because the body is a benchmark or report (it writes and
# hashes over a gigabyte, mounts a volume, or builds a very large fixture); a
# release does not run those bodies.
# A sequential run needs a terminal result for each start. The verdict
# includes skipped=N. No cases means FAIL, only skips means SKIPPED and
# exits 1. A failure takes precedence. Parallel progress has no reliable
# per-case skip information and reports skipped=unknown.
# A bare name ending in Tests must match a whole test class or target.
# Use an explicit regex such as '.*FooTests' for suffix matches.
# The log path is $HELM_TEST_LOG if set, otherwise a fresh file under
# ${TMPDIR:-/tmp}. A concurrent writer to the same log is refused
# before Swift runs. The summary line names the log used.
#
# LIMIT: an alternative is found by splitting --filter's value on every `|`
# in it — a plain splitter, not a regex parser. An alternative that carries
# its own `|` inside a group (say `Foo(A|B)Tests`) is split into two pieces,
# wrongly, neither balanced on its own, but `grep -E` only catches the piece
# whose stray `(` makes it invalid (measured: `NoSuch(A|B)Tests` ->
# "parentheses not balanced" on `NoSuch(A`, status 2, reported here as
# unreadable). Its other half's stray `)` is not an error to `grep -E` — BSD
# grep reads an unmatched `)` as a literal character, so `B)Tests` compiles,
# matches none of the selected cases (none is named that), and is reported
# the ordinary way, as an alternative that ran no test case, not as
# unreadable. Either half failing this way is still caught, one way or the
# other, rather than letting swift test's own — correct — reading of the
# whole group pass unrecorded.
#
# LIMIT: checking an alternative here means asking `grep -E`, BSD's POSIX
# ERE, whether it matches one of the selected cases; `swift test --filter`
# reads the same alternative in its own engine, measured as ICU on its
# XCTest side (by the output — `(?i)`, `\w`, `\S`, `*?` and `\Q…\E` agree
# between the two). A lookahead is a construct BSD grep has no notion of at
# all: ICU reads `Foo(?=Bar)` and BSD grep cannot parse it (measured:
# `TheMapNames(?=Real)` runs its case under `swift test` — the log carries
# its `Test Case … started` line — while `grep -E` exits 2 on it,
# "unreadable"). That failure is this checker's own reading going dark, not
# swift test's, so it is never folded into "ran no test case" — read as a
# mismatch, that would be a false claim about an alternative that ran fine
# — and is reported on its own line instead, failing closed rather than
# passing an alternative nothing here actually checked. Swift Testing
# bundles read `--filter` differently again: `--filter
# '(?<=\.)EveryPointerArrivesTests'` still ran the XCTest case but
# `swift test` itself exited 1, the log's `Note: Some test targets reported
# failures:` naming every Swift Testing bundle — that exit is read here
# through `$STATUS` regardless of its cause, which this script has not
# measured further than that.
#
# LIMIT: a quieter case sits beside that one — `\z`, `\Z`, `\A`, `\p{Lu}` and
# `[\w]` all parse under `grep -E` without error (exit 0 or 1) and are read
# as something else entirely, an escape it does not recognise standing for
# its literal letter and a character class collapsing to the characters
# written inside it (measured: `MapNamesExists\z` and
# `EveryPointer[\w]rrivesTests` each ran their case under `swift
# test` and counted 0 selected cases here). This checker cannot tell that
# count apart from a genuine typo or an unrelated `--skip`, so all three
# land in the same "ran no test case" message below rather than one of them
# being guessed at.
#
# LIMIT: an empty alternative is refused before swift test runs, because
# `swift test` reads it as a pattern that matches every test (measured for a
# trailing `|` only: the whole suite; the rest follow from the regex) and a trailing
# `|` turns a family run into the whole suite, while the count below, splitting
# on `|`, drops a trailing one and counts a leading or middle one as matching
# every selected case, so it never fails a bare one; a group's halves do fail it
# (LIMIT above), but only after the run is spent. Each --filter occurrence is judged
# on its own.
# What is refused is spelled, not parsed: a value that is empty (also
# `--filter` with no value after it, and `--filter=`), starts or ends with `|`,
# or contains `||`, `(|` or `|)`. Not refused, and reaching swift test: `(?:|A)`,
# whose empty alternative sits behind a `?:`, and any other alternative that
# matches the empty string (`A|()`, `A|.*`, `A|x?`). An escaped `\|`, a literal
# bar, is not understood: it is refused where its `|` ends the value, touches
# another bar or stands before a `)` (`A\|`, `A\||B`, `(A\|)`), and reaches
# swift test elsewhere (`\|A`, `A|\|B`), where the count's split leaves a lone
# `\` and fails the run.

# --filter can arrive as `--filter X` or `--filter=X`, and more than once;
# swift test ORs every occurrence, so every one is read here too and joined
# the same way rather than only the first.
FILTER_VALUES=()
ARGS=("$@")
for ((i = 0; i < ${#ARGS[@]}; i++)); do
  case "${ARGS[$i]}" in
    --filter=*)
      FILTER_VALUES+=("${ARGS[$i]#--filter=}")
      ;;
    --filter)
      FILTER_VALUES+=("${ARGS[$((i + 1))]:-}")
      ;;
  esac
done

# A test name holds no newline byte. `grep -E` below reads a pattern that
# carries one as two patterns split on that byte, and the empty side of
# such a split matches every line it is asked about, so a misspelled
# alternative followed by a newline then counts as a match instead of a
# miss (measured: `EveryPointerArrivesTests|` followed by a newline
# and `NoSuchTestsAtAll` counted every selected case and printed PASS).
# Refuse any --filter value carrying one — in either the `--filter X` or
# `--filter=X` form, and on any occurrence — before swift test runs at all,
# so a bad value never gets as far as spending the run. An empty alternative
# is refused the same way (LIMIT above), on each occurrence read alone.
if [ "${#FILTER_VALUES[@]}" -gt 0 ]; then
  for ALT in "${FILTER_VALUES[@]}"; do
    case "$ALT" in
      ''|'|'*|*'|'|*'||'*|*'(|'*|*'|)'*)
        echo "!! --filter value has an empty alternative, refused before swift test runs: $(printf '%q' "$ALT")" >&2
        echo "==> FAIL (runner exit=1, swift test exit=not run)  failure-lines=0  selected=0  skipped=0  log=not written"
        exit 1
        ;;
      *$'\n'*)
        echo "!! --filter value contains a newline byte, refused before swift test runs: $(printf '%q' "$ALT")" >&2
        echo "==> FAIL (runner exit=1, swift test exit=not run)  failure-lines=0  selected=0  skipped=0  log=not written"
        exit 1
        ;;
    esac
  done
fi

FILTER_VALUE=""
if [ "${#FILTER_VALUES[@]}" -gt 0 ]; then
  FILTER_VALUE="$(printf '%s|' "${FILTER_VALUES[@]}")"
  FILTER_VALUE="${FILTER_VALUE%|}"
fi

if [ -n "${HELM_TEST_LOG:-}" ]; then
  LOG="$HELM_TEST_LOG"
else
  # macOS's `mktemp` substitutes only a trailing run of `X`s in the
  # template: asked for `helm-test.XXXXXX.log` it creates that name
  # literally (measured: a second run then fails with "File exists" on the
  # literal path and swift test never starts). The run of `X`s is kept at
  # the very end for mktemp to substitute. Create the final name with
  # link(2), which fails on any existing entry, including a dangling link.
  if ! RAW="$(mktemp "${TMPDIR:-/tmp}/helm-test.XXXXXX")"; then
    echo "!! mktemp failed to reserve a log path under ${TMPDIR:-/tmp} — refusing before swift test runs" >&2
    echo "==> FAIL (runner exit=1, swift test exit=not run)  failure-lines=0  selected=0  skipped=0  log=not written"
    exit 1
  fi
  LOG="${RAW}.log"
  if ! /usr/bin/perl -e 'link($ARGV[0], $ARGV[1]) or exit 1' -- "$RAW" "$LOG"; then
    rm -f -- "$RAW"
    echo "!! could not reserve $LOG" >&2
    echo "==> FAIL (runner exit=1, swift test exit=not run)  failure-lines=0  selected=0  skipped=0  log=not written"
    exit 1
  fi
  rm -f -- "$RAW"
fi

# Hold the same open file through the verdict, including automatic logs.
# The writer inherits the lock on stdout and stderr even if Bash is killed.
# Never reopen a path for truncation after checking ownership.
log_is_current() {
  # macOS stat on /dev/fd/9 can report the descriptor filesystem's
  # device number. Compare fstat on the open file with stat on the name.
  /usr/bin/perl -e '
    my @log = stat(STDIN);
    my @path = stat($ARGV[0]);
    exit !(@log && @path && -f STDIN &&
           $log[0] == $path[0] && $log[1] == $path[1]);
  ' -- "$LOG" <&9
}
if ! { exec 9<> "$LOG"; } 2>/dev/null || ! log_is_current; then
  echo "!! cannot open a regular log at $LOG" >&2
  echo "==> FAIL (runner exit=1, swift test exit=not run)  failure-lines=0  selected=0  skipped=0  log=not written"
  exit 1
fi
if ! /usr/bin/perl -MFcntl=:flock -e 'flock(STDOUT, LOCK_EX | LOCK_NB) or exit 1' >&9; then
  echo "!! cannot lock the log at $LOG — another run may be using it" >&2
  echo "==> FAIL (runner exit=1, swift test exit=not run)  failure-lines=0  selected=0  skipped=0  log=not written"
  exit 1
fi
if ! log_is_current || ! /usr/bin/perl -e 'truncate(STDOUT, 0) or exit 1' >&9; then
  echo "!! cannot prepare the locked log at $LOG" >&2
  echo "==> FAIL (runner exit=1, swift test exit=not run)  failure-lines=0  selected=0  skipped=0  log=not written"
  exit 1
fi

echo "==> swift test --explicit-target-dependency-import-check error $* (log: $LOG)"
set +e
swift test --explicit-target-dependency-import-check error "$@" >&9 2>&1 9>&-
STATUS=$?
set -e

# On macOS opening /dev/fd/9 duplicates the descriptor and shares its
# offset. Rewind it before each reader. The caller's path can be moved
# or replaced while a reader is running, so never use it for the counts.
# Keep grep's ordinary no-match status (1) distinct from a read error (2).
read_log() {
  log_is_current || return 2
  /usr/bin/perl -e 'defined sysseek(STDIN, 0, 0) or exit 2' <&9 || return 2
  command "$@" /dev/fd/9
}
set +e
FAILURE_COUNT=$(read_log grep -cE 'with ([0-9]+ tests? skipped and )?[1-9][0-9]* failures?')
FAILURE_COUNT_STATUS=$?
NOMATCH_COUNT=$(read_log grep -c 'warning: No matching test cases were run')
NOMATCH_COUNT_STATUS=$?
LOG_LINE_COUNT=$(read_log grep -c '')
LOG_LINE_COUNT_STATUS=$?
set -e
COUNTS_UNREADABLE=0
case "$FAILURE_COUNT_STATUS" in 0|1) ;; *) COUNTS_UNREADABLE=1 ;; esac
case "$NOMATCH_COUNT_STATUS" in 0|1) ;; *) COUNTS_UNREADABLE=1 ;; esac
case "$LOG_LINE_COUNT_STATUS" in 0|1) ;; *) COUNTS_UNREADABLE=1 ;; esac
case "$FAILURE_COUNT" in ''|*[!0-9]*) COUNTS_UNREADABLE=1 ;; esac
case "$NOMATCH_COUNT" in ''|*[!0-9]*) COUNTS_UNREADABLE=1 ;; esac
case "$LOG_LINE_COUNT" in ''|*[!0-9]*) COUNTS_UNREADABLE=1 ;; esac
if [ "$COUNTS_UNREADABLE" -eq 1 ]; then
  echo "!! cannot read the log at $LOG after swift test ran (a count's exit status was neither 0 nor 1, or its output was not a plain integer) — refusing to judge a run from a log this script cannot read" >&2
  echo "==> FAIL (runner exit=1, swift test exit=$STATUS)  failure-lines=unknown  selected=unknown  skipped=unknown  log=$LOG (unreadable)"
  exit 1
fi

# A plain file and a clean grep status are still not evidence the log holds
# swift test's own output: opening a path that dups an existing descriptor —
# measured on /dev/stderr with fd 2 already opened by the parent shell —
# shares that descriptor's *offset*, so a read attempted here after swift
# test's own write left it at end-of-file reads zero bytes back, cleanly,
# status 1, the same as a log that is genuinely empty. Every real swift test
# run leaves at least "Building for debugging..." behind, so a log with no
# complete line at all is never a clean pass — it is this script failing to
# see what was actually written, and gets its own reason rather than being
# read as "0 failures, 0 selected".
if [ "$LOG_LINE_COUNT_STATUS" -eq 1 ]; then
  echo "!! the log at $LOG read back with no lines after swift test ran (exit $STATUS) — a clean run always leaves swift test's own output behind, so an empty read is never evidence of one" >&2
  echo "==> FAIL (runner exit=1, swift test exit=$STATUS)  failure-lines=unknown  selected=unknown  skipped=unknown  log=$LOG (empty on read-back)"
  exit 1
fi

# swift test's own --filter matches a regular expression against
# <target>.<class>/<method> (measured: --filter
# 'EveryPointerArrivesTests/testTheHubLinksExactlyThePagesOnDisk' selects
# exactly that one case, and a bare class name or a partial name matches by
# substring the same way). Sequentially the log spells a run case with a
# space where the filter wants a slash — `Test Case '-[Target.Class
# testMethod]' started.` — one per case swift test actually ran, whichever
# it decided to; under `--parallel` that started/failed pair is printed only
# for a case that failed, and every case, passing or not, instead gets a
# `[n/N] Testing Target.Class/method` progress line (measured: four passing
# cases under --parallel print four such lines and no started/failed pair
# at all; a failing one prints both). Both shapes are read, the sequential
# one rewritten to the same Target.Class/method spelling, and the result
# deduplicated so a failing --parallel case is not counted twice. That is
# what makes the count below the set swift test itself selected, rather
# than a guess at a name.
# The same unreadable-log gap reaches this pipeline too: grep's own exit 2
# here would have been discarded by the pipe into sed and then into
# sort -u — a pipeline's status is its last command's, and sort has no way to
# know the file grep could not open. Read each grep on its own first, so its
# $? is the one this script sees, and only hand what it found to sed once
# that status is known to be 0 or 1 (a real answer) rather than 2.
set +e
SEQ_MATCHES="$(read_log grep -oE "Test Case '-\[[A-Za-z0-9_.]+ [A-Za-z0-9_]+\]' started")"
SEQ_STATUS=$?
PARALLEL_MATCHES="$(read_log grep -oE '^\[[0-9]+/[0-9]+\] Testing [A-Za-z0-9_.]+/[A-Za-z0-9_]+')"
PARALLEL_STATUS=$?
set -e
SELECTION_UNREADABLE=0
case "$SEQ_STATUS" in 0|1) ;; *) SELECTION_UNREADABLE=1 ;; esac
case "$PARALLEL_STATUS" in 0|1) ;; *) SELECTION_UNREADABLE=1 ;; esac
if [ "$SELECTION_UNREADABLE" -eq 1 ]; then
  echo "!! cannot read the log at $LOG to find which test cases swift test selected (a read's exit status was neither 0 nor 1) — refusing to judge a run from a log this script cannot read" >&2
  echo "==> FAIL (runner exit=1, swift test exit=$STATUS)  failure-lines=unknown  selected=unknown  skipped=unknown  log=$LOG (unreadable)"
  exit 1
fi
SELECTED="$( { \
  [ -n "$SEQ_MATCHES" ] && printf '%s\n' "$SEQ_MATCHES" \
    | sed -E "s/Test Case '-\[([A-Za-z0-9_.]+) ([A-Za-z0-9_]+)\]' started/\1\/\2/"; \
  [ -n "$PARALLEL_MATCHES" ] && printf '%s\n' "$PARALLEL_MATCHES" \
    | sed -E 's/^\[[0-9]+\/[0-9]+\] Testing //'; \
  true; \
} | sort -u )"
# The same fold that hid a killed grep's status behind `FAILURE_COUNT_STATUS`
# above was still sitting here as `|| true`: measured with the count's own
# grep SIGKILLed on this path, `$?` was 137, `|| true` swallowed it back to
# 0, SELECTED_COUNT came back empty, and the run reported PASS with
# `selected=`. Read the real status and shape the same way as every other
# count taken from this log, and fail closed with `unknown` rather than pass
# a run this script could not actually count.
set +e
SELECTED_COUNT=$(printf '%s\n' "$SELECTED" | command grep -c .)
SELECTED_COUNT_STATUS=$?
set -e
case "$SELECTED_COUNT_STATUS" in 0|1) ;; *) SELECTION_UNREADABLE=1 ;; esac
case "$SELECTED_COUNT" in ''|*[!0-9]*) SELECTION_UNREADABLE=1 ;; esac
if [ "$SELECTION_UNREADABLE" -eq 1 ]; then
  echo "!! cannot read how many test case(s) swift test selected from the log at $LOG (a count's exit status was neither 0 nor 1, or its output was not a plain integer) — refusing to judge a run from a log this script cannot read" >&2
  echo "==> FAIL (runner exit=1, swift test exit=$STATUS)  failure-lines=unknown  selected=unknown  skipped=unknown  log=$LOG (unreadable)"
  exit 1
fi

SKIPPED=unknown
INCOMPLETE=0
if [ -z "$PARALLEL_MATCHES" ]; then
  # Count results by case name. A duplicate finish cannot make up for a
  # missing one, even if the total number of lines looks right.
  if ! TOTALS=$(read_log awk '
    /Test Case \047-\[[A-Za-z0-9_.]+ [A-Za-z0-9_]+\]\047 (started\.|passed |skipped |failed )/ {
      sub(/^.*Test Case \047-\[/, "")
      split($0, row, /\]\047 /)
      id = row[1]
      if (row[2] ~ /^started\./) { openCases[id]++; next }
      if (--openCases[id] < 0 || row[2] ~ /^failed /) bad = 1
      if (row[2] ~ /^skipped /) skipped++
      else if (row[2] ~ /^passed /) passed++
    }
    END {
      for (id in openCases) if (openCases[id]) bad = 1
      print skipped + 0, passed + 0, bad + 0
    }') || ! [[ "$TOTALS" =~ ^[0-9]+\ [0-9]+\ [01]$ ]]; then
    echo "!! could not count completed cases in $LOG" >&2
    echo "==> FAIL (runner exit=1, swift test exit=$STATUS)  failure-lines=$FAILURE_COUNT  selected=$SELECTED_COUNT  skipped=unknown  log=$LOG"
    exit 1
  fi
  read -r SKIPPED PASSED INCOMPLETE <<< "$TOTALS"
fi

UNMATCHED=()
UNREADABLE=()
ZERO_RAN=0
if [ -n "$FILTER_VALUE" ]; then
  if [ "$SELECTED_COUNT" -eq 0 ] && [ "$NOMATCH_COUNT" -eq 0 ]; then
    # Zero cases ran and swift test never said it looked. That is not
    # necessarily a filter mismatch — a usage error (an unrecognised
    # argument, say) also ran no case and said no such thing — so naming
    # the filter's alternatives here would blame a guessed cause; say only
    # what is known: no case ran, swift test's own exit status, and where
    # to read why.
    echo "!! 0 test case(s) ran and swift test never reported a search — swift test exited $STATUS, read $LOG" >&2
    ZERO_RAN=1
  else
    ZERO_RAN=0
    echo "==> Per-alternative counts (of $SELECTED_COUNT selected test case(s)):"
    # A --filter value cannot carry a newline byte here — it was refused
    # above, before swift test ran — so splitting it on `|` is nothing more
    # than a plain `read -ra` from a here-string, and a non-empty
    # FILTER_VALUE (guaranteed by the check this block is nested in) always
    # splits into at least one alternative, so the loop below needs no
    # separate zero-element guard.
    IFS='|' read -ra ALTERNATIVES <<< "$FILTER_VALUE"
    for ALT in "${ALTERNATIVES[@]}"; do
      set +e
      PATTERN="$ALT"
      if [[ "$ALT" =~ ^[A-Za-z0-9_]+Tests$ ]]; then
        PATTERN="(^|[.])$ALT([./]|$)"
      fi
      COUNT="$(printf '%s\n' "$SELECTED" | command grep -cE -- "$PATTERN")"
      GREP_STATUS=$?
      set -e
      if [ "$GREP_STATUS" -eq 2 ]; then
        echo "    '$ALT' -> unreadable by grep -E, BSD's POSIX ERE (grep exited 2) — swift test's own filter may still have matched it" >&2
        UNREADABLE+=("$ALT")
        continue
      fi
      # Status 2 above is grep -E refusing to parse the alternative — its own
      # meaning, handled and reported as such. Any other non-0/1 status (137
      # for a killed grep, measured with $COUNT left empty and this gate
      # absent: `[: : integer expression expected` on the `-eq 0` check
      # below, waved through as a passing alternative) is this script
      # failing to read its own count, and a shape that is not a plain
      # integer is the same failure by another door.
      COUNT_UNREADABLE=0
      case "$GREP_STATUS" in 0|1) ;; *) COUNT_UNREADABLE=1 ;; esac
      case "$COUNT" in ''|*[!0-9]*) COUNT_UNREADABLE=1 ;; esac
      if [ "$COUNT_UNREADABLE" -eq 1 ]; then
        echo "!! cannot read how many selected test case(s) matched '$ALT' from the log at $LOG (grep's exit status was neither 0, 1 nor 2, or its output was not a plain integer) — refusing to judge a run from a log this script cannot read" >&2
        echo "==> FAIL (runner exit=1, swift test exit=$STATUS)  failure-lines=unknown  selected=unknown  skipped=unknown  log=$LOG (unreadable)"
        exit 1
      fi
      echo "    '$ALT' -> $COUNT"
      if [ "$COUNT" -eq 0 ]; then
        UNMATCHED+=("$ALT")
      fi
    done
  fi
fi

FAIL=0
if [ "$STATUS" -ne 0 ]; then
  echo "!! swift test itself exited $STATUS" >&2
  FAIL=$STATUS
fi
if [ "$FAILURE_COUNT" -gt 0 ]; then
  echo "!! log carries a failure line the pattern in this header finds ($FAILURE_COUNT)" >&2
  [ "$FAIL" -eq 0 ] && FAIL=1
fi
if [ "$NOMATCH_COUNT" -gt 0 ]; then
  echo "!! log carries \"No matching test cases were run\" ($NOMATCH_COUNT) — 0 cases ran" >&2
  [ "$FAIL" -eq 0 ] && FAIL=1
fi
if [ "${#UNMATCHED[@]}" -gt 0 ]; then
  # No selected case matched the alternative as grep -E reads it: a typo in
  # the alternative is one cause, a --skip covering it is another, and a
  # construct grep -E parses without error but reads unlike swift test's own
  # ICU engine (`\z`, `\A`, `\p{Lu}`, `[\w]` and the like) is a third, just
  # as ordinary — say only that it ran none as checked here, not that it
  # failed to match under swift test.
  echo "!! filter alternative(s) ran no test case as grep -E reads it: ${UNMATCHED[*]}" >&2
  [ "$FAIL" -eq 0 ] && FAIL=1
fi
if [ "${#UNREADABLE[@]}" -gt 0 ]; then
  # This checker's own grep -E could not parse the alternative; swift test
  # reads --filter in a different engine and may have matched it anyway, so
  # this is not "ran no test case" — say only that it went unchecked, and
  # fail closed rather than pass an alternative nothing here verified.
  echo "!! filter alternative(s) could not be checked (unreadable by grep -E): ${UNREADABLE[*]}" >&2
  [ "$FAIL" -eq 0 ] && FAIL=1
fi
if [ "$ZERO_RAN" -eq 1 ] || [ "$SELECTED_COUNT" -eq 0 ]; then
  if [ -z "$FILTER_VALUE" ]; then echo "!! no cases were selected" >&2; fi
  [ "$FAIL" -eq 0 ] && FAIL=1
fi
if [ "$INCOMPLETE" -ne 0 ]; then
  echo "!! the log contains a failed or incomplete test case" >&2
  [ "$FAIL" -eq 0 ] && FAIL=1
fi
# The last line printed has to carry this runner's own verdict, not just
# swift test's exit status — swift test can exit 0 while an unmatched
# --filter alternative still fails the run (or exit non-zero itself), and a
# reader taking only the tail (the header warns against it, but it happens)
# must not read that as green.
if [ "$FAIL" -eq 0 ] && [ "$SKIPPED" != unknown ] && [ "$PASSED" -eq 0 ]; then
  VERDICT=SKIPPED
  FAIL=1
elif [ "$FAIL" -eq 0 ]; then
  VERDICT=PASS
else
  VERDICT=FAIL
fi
if ! log_is_current; then
  echo "!! the log at $LOG changed during the run" >&2
  VERDICT=FAIL
  FAIL=1
fi
echo "==> $VERDICT (runner exit=$FAIL, swift test exit=$STATUS)  failure-lines=$FAILURE_COUNT  selected=$SELECTED_COUNT  skipped=$SKIPPED  log=$LOG"
exit $FAIL
