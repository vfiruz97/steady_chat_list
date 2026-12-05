#!/bin/sh
# Analyzes the complete Dart programs in the docs: every ```dart block
# that has an import of its own and declares a class. Fragments (a call,
# a constructor, an import alone) are not checked. Run from anywhere; exits with 1 when a block has an issue.
cd "$(dirname "$0")/.." || exit 1
out=packages/steady_chat_list/test/.doc_snippets
rm -rf "$out" && mkdir -p "$out"
trap 'rm -rf "$out"' EXIT
n=0
for doc in README.md packages/steady_chat_list/README.md \
  packages/steady_chat_list/AI_GUIDE.md \
  packages/steady_chat_list/example/README.md; do
  name=$(echo "$doc" | tr '/.' '__' | tr '[:upper:]' '[:lower:]')
  awk -v out="$out" -v name="$name" '
    /^```dart/ { inside = 1; block = ""; start = NR; next }
    /^```/ && inside {
      inside = 0
      if (block ~ /(^|\n)import \047package:/ && block ~ /(^|\n)class /) {
        file = sprintf("%s/%s_line_%d.dart", out, name, start)
        printf "// %s\n%s", name, block > file
        close(file)
      }
      next
    }
    inside { block = block $0 "\n" }
  ' "$doc"
done
n=$(ls "$out" | wc -l | tr -d ' ')
if [ "$n" -eq 0 ]; then
  echo "No complete Dart program found in the docs."
  exit 1
fi
log=$(mktemp)
(cd packages/steady_chat_list && flutter analyze --no-pub test/.doc_snippets) \
  >"$log" 2>&1
code=$?
if [ $code -eq 0 ]; then
  echo "$n complete Dart programs in the docs analyzed: no issues."
else
  # The file name says which doc and which line the block starts at.
  grep -v '^Analyzing' "$log" | sed 's/test\/\.doc_snippets\///'
fi
rm -f "$log"
exit $code
