#!/usr/bin/env bash
# Runs the command blocks of README.md exactly as written, the way a person following it would.
#
#   readme-steps.sh install   the "Install" block, in a new empty folder
#   readme-steps.sh test      the "Run the tests" block, in the folder the install block ended in
#   readme-steps.sh urls      every URL of the "Open" table must answer HTTP 200
#
# A block is the README text between <!-- ci:NAME --> and <!-- /ci:NAME -->.
# The README's `git clone https://github.com/...` line is served from this checkout (same commit)
# through git's url.<base>.insteadOf, so the step also works while the repository is private.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
work="${RUNNER_TEMP:-/tmp}/readme-run"

# All lines between the markers.
section() {
  awk -v tag="$1" '
    $0 ~ "<!-- ci:" tag " -->"  { inside = 1; next }
    $0 ~ "<!-- /ci:" tag " -->" { inside = 0; next }
    inside                      { print }
  ' "$repo/README.md"
}

# The commands of the fenced code block between the markers.
block() {
  section "$1" | awk '/^```/ { fence = !fence; next } fence { print }'
}

case "${1:-}" in
  install)
    rm -rf "$work" && mkdir -p "$work"
    block install > "$work/install.sh"
    [ -s "$work/install.sh" ] || { echo "no install block in the README" >&2; exit 1; }
    url=$(awk '$1 == "git" && $2 == "clone" { print $3; exit }' "$work/install.sh")
    if [ -n "$url" ]; then git config --global url."file://$repo".insteadOf "$url"; fi
    echo 'pwd > "$READMERUN_CWD"' >> "$work/install.sh"
    echo "--- README install block:"; cat "$work/install.sh"; echo "---"
    (cd "$work" && READMERUN_CWD="$work/cwd" bash -euxo pipefail install.sh)
    ;;
  test)
    block test > "$work/test.sh"
    [ -s "$work/test.sh" ] || { echo "no test block in the README" >&2; exit 1; }
    echo "--- README test block:"; cat "$work/test.sh"; echo "---"
    (cd "$(cat "$work/cwd")" && bash -euxo pipefail "$work/test.sh")
    ;;
  urls)
    user="${IRIS_USER:-superuser}"; password="${IRIS_PASSWORD:-SYS}"; failed=0; count=0
    while IFS= read -r url; do
      count=$((count + 1))
      code=$(curl -s -o /dev/null -L -u "$user:$password" -w '%{http_code}' "$url" || true)
      printf '%s %s\n' "$code" "$url"
      [ "$code" = 200 ] || failed=1
    done < <(section urls | grep -o 'http://localhost:[0-9]*[^ |)<>`]*' | sort -u)
    [ "$count" -gt 0 ] || { echo "no URLs found in the README" >&2; exit 1; }
    exit "$failed"
    ;;
  *)
    echo "usage: $0 install|test|urls" >&2; exit 2
    ;;
esac
