#!/usr/bin/env bash
# Installs this module from its IPM package into a fresh SCO container, the way a user installs it from the
# community registry, and leaves the application running for the README's checks:
#   - docker-compose.yml with .github/ipm/compose.yml: the sco service runs the plain SCO image (none of this
#     repository's files) and ipm-registry serves the package in $IPM_DIST as the community registry would;
#   - .github/ipm/install.script, in the SC namespace: IPM in %SYS and enabled in SC (as the image build
#     installs it), the registry stand-in as the only repository, zpm "install <module>", then the module's
#     FinishInstall, Verify and AfterStart (what the image build and the container start hook run);
#   - tests/ is copied into the installed module's folder, where <package>.Setup.RunTests() looks for it,
#     when the package does not carry it (IPM's Package phase leaves the unit tests out).
# Usage: IPM_DIST=<folder> .github/ipm/install-package.sh
# With IPM_REGISTRY=<url> set, zpm "install" uses that registry in place of the stand-in (ipm-registry.yml:
# the community registry, https://pm.community.intersystems.com/).
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${IPM_DIST:?set IPM_DIST to the folder that holds the package}"
export COMPOSE_FILE=${COMPOSE_FILE:-docker-compose.yml:.github/ipm/compose.yml}
SCO_IMAGE=${SCO_IMAGE:-$(sed -n 's/^ARG SCO_IMAGE=//p' Dockerfile)}
export SCO_IMAGE IPM_DIST
name=$(sed -n 's:.*<Name>\(.*\)</Name>.*:\1:p' module.xml | head -n 1)
app=$(sed -n 's:.*<Resource Name="\([A-Za-z0-9]*\)\.PKG"/>.*:\1:p' module.xml | head -n 1)
ipm=$(sed -n 's/.*Parameter IPMVERSION = "\(.*\)";.*/\1/p' docker/Installer.cls)

# Wait until a session in the SC namespace answers.
wait_for_iris() {
  for _ in $(seq 1 120); do
    if printf 'write "IRIS IS UP",!\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC 2>/dev/null | grep -q "IRIS IS UP"; then
      return 0
    fi
    sleep 2
  done
  echo "IRIS did not answer in the SC namespace" >&2
  docker compose logs --tail 50 sco >&2
  return 1
}

docker compose up -d --build
wait_for_iris

echo "== The SCO container has none of the repository's files (/home/irisowner/app) and no module of IPM's yet:"
docker compose exec -T sco sh -c 'ls -d /home/irisowner/app 2>&1; ls /usr/irissys/ipm 2>&1; true'

docker compose exec -T -e IPM_MODULE="$name" -e IPM_APP="$app" -e IPM_VERSION="$ipm" \
  -e IPM_REGISTRY="${IPM_REGISTRY:-http://ipm-registry:8080/}" sco iris session IRIS -U SC < .github/ipm/install.script

root=$(docker compose exec -T sco cat /tmp/ipm-module-root)
echo "== The installed module's folder, $root (the package, unpacked by IPM):"
docker compose exec -T sco ls -la "$root"
echo "== What the registry stand-in served:"
docker compose logs --no-color ipm-registry | grep -E 'serving|GET|POST' || true

# RunTests() looks for the unit tests in the module's folder. IPM's own package leaves them out (they belong
# to the test phase); the repository archive has them.
if docker compose exec -T sco test -d "${root%/}/tests"; then
  echo "== The package has the unit tests (tests/)"
else
  echo "== The package has no unit tests: tests/ copied into the module's folder for the README's test command"
  docker compose cp tests "sco:$root"
fi
# The SCO container keeps what was installed in it: wait for every service to be healthy, recreate none.
docker compose up -d --no-recreate --wait --wait-timeout 600
docker compose ps
