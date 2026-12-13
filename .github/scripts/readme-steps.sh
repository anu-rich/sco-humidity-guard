#!/usr/bin/env bash
# Runs the commands of README.md and docs/ exactly as written, the way a person following them would.
#
#   readme-steps.sh install    README.md, "Install", in a new empty folder
#   readme-steps.sh urls       every address of README.md and docs/INSTALL.md must answer HTTP 200, at the latest the
#                              second time
#   readme-steps.sh test       docs/INSTALL.md, "Run the tests", in the folder the install block ended in
#   readme-steps.sh visitors   docs/REFERENCE.md, "Several visitors at once", in the same folder
#   readme-steps.sh links      every link of README.md and docs/ into this repository leads to a file and a section that
#                              exist, and README.md has no relative ones (links.py says why)
#
# A block is the text between <!-- ci:NAME --> and <!-- /ci:NAME -->.
# The README's `git clone https://github.com/...` line is served from this checkout (same commit)
# through git's url.<base>.insteadOf, so the step also works while the repository is private.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
work="${RUNNER_TEMP:-/tmp}/readme-run"

# All lines between the markers NAME in the files given.
section() {
  local name=$1; shift
  (cd "$repo" && awk -v tag="$name" '
    $0 ~ "<!-- ci:" tag " -->"  { inside = 1; next }
    $0 ~ "<!-- /ci:" tag " -->" { inside = 0; next }
    inside                      { print }
  ' "$@")
}

# The commands of the fenced code block between the markers, as a script; there must be some.
script() {
  section "$@" | awk '/^```/ { fence = !fence; next } fence { print }' > "$work/$1.sh"
  [ -s "$work/$1.sh" ] || { echo "no block $1 in $2" >&2; exit 1; }
  echo "--- $2, block $1:"; cat "$work/$1.sh"; echo "---"
}

case "${1:-}" in
  install)
    rm -rf "$work" && mkdir -p "$work"
    script install README.md
    url=$(awk '$1 == "git" && $2 == "clone" { print $3; exit }' "$work/install.sh")
    if [ -n "$url" ]; then git config --global url."file://$repo".insteadOf "$url"; fi
    echo 'pwd > "$READMERUN_CWD"' >> "$work/install.sh"
    (cd "$work" && READMERUN_CWD="$work/cwd" bash -euxo pipefail install.sh)
    ;;
  test)
    script test docs/INSTALL.md
    (cd "$(cat "$work/cwd")" && bash -euxo pipefail "$work/test.sh")
    ;;
  visitors)
    script visitors docs/REFERENCE.md
    (cd "$(cat "$work/cwd")" && bash -euxo pipefail "$work/visitors.sh")
    ;;
  urls)
    user="${IRIS_USER:-superuser}"; password="${IRIS_PASSWORD:-SYS}"; failed=0; count=0
    ask() { curl -s -o "$work/answer" -L -u "$user:$password" -w '%{http_code}' "$1" || true; }
    while IFS= read -r url; do
      count=$((count + 1))
      code=$(ask "$url")
      printf '%s %s\n' "$code" "$url"
      if [ "$code" != 200 ]; then
        # seen once: SCO's Data API answered 500 during the first run of SCO's per-minute task. Show it and ask once more
        head -c 600 "$work/answer"; echo; sleep 10
        code=$(ask "$url")
        printf '%s %s (asked again)\n' "$code" "$url"
        [ "$code" = 200 ] || failed=1
      fi
    done < <(section urls README.md docs/INSTALL.md | grep -o 'http://localhost:[0-9]*[^ |)<>`]*' | sort -u)
    echo "$count addresses"
    [ "$count" -ge 11 ] || { echo "only $count addresses found in README.md and docs/INSTALL.md" >&2; exit 1; }
    exit "$failed"
    ;;
  links)
    python3 "$repo/.github/scripts/links.py"
    ;;
  *)
    echo "usage: $0 install|urls|test|visitors|links" >&2; exit 2
    ;;
esac
