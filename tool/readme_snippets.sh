#!/usr/bin/env bash
#
# Compiles every Dart snippet of the README's form sections ("Lead Generation
# forms" and, when present, "Preference Collector surveys" and "Save to Wallet")
# and of its Carousel
# guide ("Carousel", once its heading is followed by the line
# "<!-- Every Dart listing in this section is compiled by"), each as its own
# library, against this checkout, so a documented call that does not exist (or a
# snippet missing an import) fails here instead of in a publisher's first
# integration. Snippets must compile as written: imports included.
#
# Usage:
#   tool/readme_snippets.sh               # this checkout's README
#   tool/readme_snippets.sh --from v0.10.0
#
# --from <git ref> compiles the README of that ref (a released version) against
# this checkout instead: code a publisher copied from the previous release must
# keep compiling (pre-mortem PM-10). CI runs it with the latest release tag.
#
# Writes a throwaway package under build/readme_snippets (recreated each run) and
# runs `flutter analyze --fatal-infos` on it. Needs network for `flutter pub get`
# (the snippets use url_launcher, the app's own dependency for opening links).
set -euo pipefail

cd "$(dirname "$0")/.."
root="$(pwd)"
out=build/readme_snippets

from=""
if [ "${1:-}" = "--from" ]; then
  from="${2:?--from needs a git ref, for example v0.10.0}"
elif [ $# -gt 0 ]; then
  echo "usage: tool/readme_snippets.sh [--from <git ref>]" >&2
  exit 2
fi

rm -rf "$out"
mkdir -p "$out/lib"

readme="$root/README.md"
if [ -n "$from" ]; then
  readme="$out/README.from.md"
  if ! git show "$from:README.md" > "$readme"; then
    echo "readme_snippets: cannot read README.md at '$from'." >&2
    echo "  Fix: fetch tags (git fetch --tags) or pass a ref that exists." >&2
    exit 1
  fi
  echo "compiling the README of $from against this checkout"
fi

python3 -I - "$readme" "$out/lib" ${from:+--from} <<'EOF'
import sys
readme, dest = sys.argv[1], sys.argv[2]
lines = open(readme, encoding="utf-8").read().split("\n")
count, block, first = 0, None, 0
compiled_marker = "<!-- Every Dart listing in this section is compiled by"
current = "--from" not in sys.argv[3:]
for title in ("## Lead Generation forms", "## Preference Collector surveys", "## Save to Wallet", "## Carousel"):
    start = next((i for i, l in enumerate(lines) if l == title), None)
    if start is None:
        if title == "## Lead Generation forms":
            sys.exit("no 'Lead Generation forms' section in the README")
        if title == "## Carousel" and current:
            sys.exit("no 'Carousel' section in the README")
        continue
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("## ")), len(lines))
    if title == "## Carousel":
        # A released README from before the guide holds Carousel listings that were never
        # compiled; only a section that declares itself compiled is held to it.
        marked = any(l.startswith(compiled_marker) for l in lines[start:end])
        if not marked:
            if current:
                sys.exit("the README's Carousel section lacks the line '" + compiled_marker + " ...'")
            continue
    for i in range(start, end):
        line = lines[i]
        if line.startswith("```dart"):
            block, first = [], i + 1
        elif line.startswith("```") and block is not None:
            count += 1
            with open(f"{dest}/snippet_{count}_line_{first + 1}.dart", "w", encoding="utf-8") as f:
                f.write("\n".join(block) + "\n")
            block = None
        elif block is not None:
            block.append(line)
if count == 0:
    sys.exit("no Dart snippet found in the README's form sections")
print(f"{count} snippet(s) extracted")
EOF

cat > "$out/pubspec.yaml" <<EOF
name: readme_snippets
publish_to: none
environment:
  sdk: ^3.6.0
dependencies:
  flutter:
    sdk: flutter
  admoai:
    path: $root
  url_launcher: ^6.3.0
EOF

(cd "$out" && flutter pub get > /dev/null && flutter analyze --fatal-infos lib)
