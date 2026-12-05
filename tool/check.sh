#!/bin/sh
# Everything that must be clean before a commit, in one run.
#
#   tool/check.sh                  format, analyze, all test suites, and
#                                  the complete programs in the docs
#   BASE=develop tool/check.sh     also: which existing files differ from BASE
#   MIN_FLUTTER=/path/to/flutter-3.24/bin tool/check.sh
#                                  also: analyze and test the two published
#                                  packages on the minimum SDK, in a copy
#   COVERAGE=1 tool/check.sh       also: the lines of lib/ no test ran
#
# Every step has a time limit: a widget test that waits for a real future
# stops without failing, and would hang the run.
#
# Exits with 1 when a step failed. The steps that are asked for with a
# variable only report.
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
failed=""
limit=${STEP_LIMIT:-900}

# step <name> <directory> <command...>: runs it, prints the last line and
# keeps the whole output in a file when it failed.
step() {
  name=$1
  dir=$2
  shift 2
  log=$(mktemp)
  (
    cd "$root/$dir" || exit 1
    "$@" >"$log" 2>&1 &
    pid=$!
    # The watchdog must not hold the output of this script open.
    (sleep "$limit" && kill "$pid" && echo "TIME LIMIT of ${limit}s" >>"$log") \
      >/dev/null 2>&1 &
    watchdog=$!
    wait "$pid"
    code=$?
    pkill -P "$watchdog" 2>/dev/null
    kill "$watchdog" 2>/dev/null
    exit $code
  )
  code=$?
  last=$(tr '\r' '\n' <"$log" | grep -v '^[[:space:]]*$' | tail -1 | sed 's/\x1b\[[0-9;]*m//g')
  if [ $code -eq 0 ]; then
    printf 'ok    %-28s %s\n' "$name" "$last"
    rm -f "$log"
  else
    printf 'FAIL  %-28s %s\n      output: %s\n' "$name" "$last" "$log"
    failed="$failed $name"
  fi
}

step format . dart format --output=none --set-exit-if-changed .
step analyze . flutter analyze
step "core tests" packages/steady_chat_list_core dart test
step "core tests in Chrome" packages/steady_chat_list_core dart test -p chrome
step "flutter tests" packages/steady_chat_list flutter test
step "drift tests" packages/steady_chat_list_drift dart test
step "example tests" example flutter test
step "programs in the docs" . tool/doc_snippets.sh

if [ -n "$COVERAGE" ]; then
  echo
  echo "Lines of lib/ that no test ran:"
  for package in steady_chat_list_core steady_chat_list; do
    (
      cd "packages/$package" || exit 1
      rm -rf coverage
      if [ "$package" = steady_chat_list ]; then
        flutter test --coverage >/dev/null 2>&1
      else
        dart test --coverage=coverage >/dev/null 2>&1
        dart pub global run coverage:format_coverage --lcov --in=coverage \
          --out=coverage/lcov.info --report-on=lib \
          --packages=.dart_tool/package_config.json >/dev/null 2>&1 ||
          echo "  (needs: dart pub global activate coverage)"
      fi
      if [ -f coverage/lcov.info ]; then
        awk -F: -v package="$package" '
          /^SF:/ { file = $2; sub(/.*\/lib\//, "lib/", file) }
          /^DA:/ { split($2, a, ","); total++; if (a[2] == 0) { missed++; lines[file] = lines[file] " " a[1] } }
          END {
            for (f in lines) printf "  %s/%s:%s\n", package, f, lines[f]
            printf "  %s: %d of %d lines covered\n", package, total - missed, total
          }' coverage/lcov.info
      fi
      rm -rf coverage
    )
  done
fi

if [ -n "$MIN_FLUTTER" ]; then
  echo
  echo "Minimum SDK: $("$MIN_FLUTTER/flutter" --version 2>/dev/null | head -1)"
  copy=$(mktemp -d)
  mkdir -p "$copy/packages"
  rsync -a --exclude .dart_tool --exclude build --exclude pubspec.lock \
    packages/steady_chat_list packages/steady_chat_list_core "$copy/packages/"
  root=$copy
  step "min SDK: core get" packages/steady_chat_list_core "$MIN_FLUTTER/dart" pub get
  step "min SDK: core analyze" packages/steady_chat_list_core "$MIN_FLUTTER/dart" analyze
  step "min SDK: core tests" packages/steady_chat_list_core "$MIN_FLUTTER/dart" test
  step "min SDK: flutter get" packages/steady_chat_list "$MIN_FLUTTER/flutter" pub get
  step "min SDK: flutter analyze" packages/steady_chat_list "$MIN_FLUTTER/flutter" analyze
  step "min SDK: flutter tests" packages/steady_chat_list "$MIN_FLUTTER/flutter" test
  root=$(pwd)
  [ -z "$failed" ] && rm -rf "$copy"
fi

if [ -n "$BASE" ]; then
  echo
  echo "Files that exist on $BASE and differ from it (a new feature should"
  echo "list none under packages/*/lib and packages/*/test):"
  git diff --stat --diff-filter=MDR "$BASE" -- packages example benchmarks | sed 's/^/  /'
fi

# The tests may touch the lock file of the example.
git checkout -q example/pubspec.lock 2>/dev/null

echo
if [ -n "$failed" ]; then
  echo "FAILED:$failed"
  exit 1
fi
echo "All checks passed."
