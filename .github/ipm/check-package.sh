#!/usr/bin/env bash
# Checks that the IPM package in $IPM_DIST carries what the install needs.
# Arguments: paths relative to the module's folder. A folder (ending in /) must be in the package with every
# file git tracks in it; a file must be in the package.
# Usage: IPM_DIST=<folder> .github/ipm/check-package.sh module.xml web/ ...
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../.."
: "${IPM_DIST:?set IPM_DIST to the folder that holds the package}"
name=$(sed -n 's:.*<Name>\(.*\)</Name>.*:\1:p' module.xml | head -n 1)
version=$(sed -n 's:.*<Version>\(.*\)</Version>.*:\1:p' module.xml | head -n 1)
package="$IPM_DIST/$name-$version.tgz"
[ "$#" -gt 0 ] || { echo "usage: $0 <path>..." >&2; exit 2; }

# IPM writes some names with doubled slashes (modules//python): compare normalized names.
files=$(tar -tzf "$package" | sed -e 's://*:/:g' -e 's:^\./::' | grep -v '/$' | sort -u)
missing=0
for want in "$@"; do
  if [[ "$want" == */ ]]; then
    tracked=$(git ls-files -- "$want" | sort -u)
    if [ -z "$tracked" ]; then
      echo "NOT CHECKED: git tracks no file in $want"
      missing=1
      continue
    fi
    absent=$(comm -23 <(printf '%s\n' "$tracked") <(printf '%s\n' "$files"))
    if [ -z "$absent" ]; then
      echo "in the package: $want (all $(printf '%s\n' "$tracked" | wc -l) files git tracks there)"
    else
      echo "NOT in the package: $(printf '%s\n' "$absent" | wc -l) of the $(printf '%s\n' "$tracked" | wc -l) files of $want:"
      printf '    %s\n' $absent
      missing=1
    fi
  elif grep -qxF -- "$want" <<< "$files"; then
    echo "in the package: $want"
  else
    echo "NOT in the package: $want"
    missing=1
  fi
done
[ "$missing" = 0 ] && echo "The package carries everything listed." || echo "The package lacks files the install needs."
exit "$missing"
