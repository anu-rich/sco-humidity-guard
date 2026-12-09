#!/usr/bin/env bash
# Builds this module's package for the community IPM registry, from a clean copy of the commit, in one of
# the two ways a package gets there. The result, <module>-<version>.tgz, goes to $IPM_DIST.
#
#   ipm-package (default): the way IPM's `publish` builds it.
#     1. A fresh SCO container gets the commit's files (git archive HEAD) at /home/irisowner/app/ and runs
#        docker/install.script, the Docker image's own install: IPM in %SYS, then zpm "load" of the module's
#        folder, which runs the phases that `publish` runs first (Reload, Validate, Compile, Activate).
#     2. zpm "package <module> -only" runs IPM's Package phase, whose result `publish` uploads.
#
#   repository-archive: the way the registry builds a package from a GitHub repository (zpm-registry,
#     ZPM.Package: Publish and LoadPackage): the archive of the repository's default branch is unpacked and
#     packed again from its folder, without .git. The packages Open Exchange has published on the
#     community registry have this form. Here, the archive is the commit's (git archive HEAD).
#
# Usage: IPM_DIST=<folder> .github/ipm/build-package.sh [ipm-package|repository-archive]
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${IPM_DIST:?set IPM_DIST to the folder that receives the package}"
mode=${1:-ipm-package}
name=$(sed -n 's:.*<Name>\(.*\)</Name>.*:\1:p' module.xml | head -n 1)
version=$(sed -n 's:.*<Version>\(.*\)</Version>.*:\1:p' module.xml | head -n 1)
image=${SCO_IMAGE:-$(sed -n 's/^ARG SCO_IMAGE=//p' Dockerfile)}
package="$IPM_DIST/$name-$version.tgz"
container=ipm-package
mkdir -p "$IPM_DIST"

# Wait until a session in the SC namespace answers.
wait_for_iris() {
  for _ in $(seq 1 120); do
    if printf 'write "IRIS IS UP",!\nhalt\n' | docker exec -i "$container" iris session IRIS -U SC 2>/dev/null | grep -q "IRIS IS UP"; then
      return 0
    fi
    sleep 2
  done
  echo "IRIS did not answer in the SC namespace" >&2
  docker logs --tail 50 "$container" >&2
  return 1
}

case "$mode" in
  ipm-package)
    docker rm -f "$container" > /dev/null 2>&1 || true
    docker run -d --name "$container" "$image" > /dev/null
    wait_for_iris

    echo "== Folder install of $name from a clean copy of commit $(git rev-parse --short HEAD) (docker/install.script)"
    git archive --prefix=app/ HEAD | docker cp - "$container:/home/irisowner/"
    docker exec -u root "$container" chown -R irisowner:irisowner /home/irisowner/app
    docker exec -i "$container" iris session IRIS -U SC < docker/install.script
    docker exec "$container" test -f /home/irisowner/app/.install-ok || { echo "The folder install failed; see above." >&2; exit 1; }

    echo "== IPM's Package phase: zpm \"package $name -only\""
    docker exec -i "$container" iris session IRIS -U SC <<SCRIPT
set sc = ##class(%IPM.Main).Shell("package $name -only -v -path /tmp/ipm-package/$name-$version/")
if 'sc write !,"PACKAGE FAILED: ",\$system.Status.GetErrorText(sc),! do \$system.Process.Terminate(\$job, 1)
halt
SCRIPT
    docker cp "$container:/tmp/ipm-package/$name-$version.tgz" "$IPM_DIST/"
    docker rm -f "$container" > /dev/null
    ;;
  repository-archive)
    echo "== The repository's archive at commit $(git rev-parse --short HEAD), packed again without .git"
    work=$(mktemp -d)
    git archive --prefix="$name-main/" HEAD | tar -x -C "$work"
    tar --exclude=.git -zcf "$package" -C "$work/$name-main" .
    rm -rf "$work"
    ;;
  *)
    echo "usage: $0 [ipm-package|repository-archive]" >&2
    exit 2
    ;;
esac

echo "== The package ($mode): $name-$version.tgz, $(wc -c < "$package") bytes, SHA-1 $(sha1sum "$package" | cut -c1-40)"
tar -tzvf "$package"
