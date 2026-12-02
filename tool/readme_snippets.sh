#!/usr/bin/env bash
#
# Compiles every Dart snippet of the README's "Lead Generation forms" section, each
# as its own library, against this checkout, so a documented call that does not
# exist (or a snippet missing an import) fails here instead of in a publisher's
# first integration. Snippets must compile as written: imports included.
#
# Usage:
#   tool/readme_snippets.sh
#
# Writes a throwaway package under build/readme_snippets (recreated each run) and
# runs `flutter analyze --fatal-infos` on it. Needs network for `flutter pub get`
# (the snippets use url_launcher, the app's own dependency for opening links).
set -euo pipefail

cd "$(dirname "$0")/.."
root="$(pwd)"
out=build/readme_snippets

rm -rf "$out"
mkdir -p "$out/lib"

python3 -I - "$root/README.md" "$out/lib" <<'EOF'
import sys
readme, dest = sys.argv[1], sys.argv[2]
lines = open(readme, encoding="utf-8").read().split("\n")
start = next(i for i, l in enumerate(lines) if l == "## Lead Generation forms")
end = next(i for i in range(start + 1, len(lines)) if lines[i].startswith("## "))
count, block, first = 0, None, 0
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
    sys.exit("no Dart snippet found in the Lead Generation forms section")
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
