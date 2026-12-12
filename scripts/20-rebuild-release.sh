#!/bin/bash
# Rebuilds a release from GitHub only and compares the packages, byte for byte,
# with the ones published in the release (reproducible build check).
#
#   docker run --rm -v "$PWD/scripts:/s:ro" debian:12 bash /s/20-rebuild-release.sh deb12-6
#   bash scripts/20-rebuild-release.sh deb12-6        (as root, on a disposable Debian 12)
#
# The argument can also be a commit; SUMS=<file> compares with a local
# SHA256SUMS instead of the release (used by the workflow, job reproducible).
#
# Nothing of the local machine is used: the project is cloned at the tag, the
# YaST sources are fetched at the commits pinned by scripts/00-fetch-sources.sh,
# and build.sh runs with the commit time as SOURCE_DATE_EPOCH, like the workflow.
set -euo pipefail
TAG=${1:?usage: $0 <tag, e.g. deb12-6>}
REPO=${REPO:-Jarodbf/yast-debian12}
DIR=${DIR:-/work}
export LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive

apt-get update -qq
apt-get install -y -qq --no-install-recommends git ca-certificates curl >/dev/null
git -c core.autocrlf=false clone -q -c core.autocrlf=false "https://github.com/$REPO.git" "$DIR"
cd "$DIR"
git -c advice.detachedHead=false checkout -q "$TAG"
bash scripts/00-fetch-sources.sh
export WORK=$DIR SOURCE_DATE_EPOCH=$(git log -1 --format=%ct)
bash build.sh deps libyui libyui-ncurses devtools core ycp-ui-bindings ruby-bindings \
  hardware-detection gems yast2 storage-compat network country ntp-client \
  $(git grep -q '^step_journal()' build.sh && echo journal) \
  $(git grep -q '^step_services-manager()' build.sh && echo services-manager) > /dev/null 2>&1 ||
  { echo "build failed: see $DIR/logs"; exit 1; }

# the release names the files with "." instead of "~"
if [ -n "${SUMS:-}" ]; then
  cat "$SUMS"
else
  curl -fsSL "https://github.com/$REPO/releases/download/$TAG/SHA256SUMS"
fi | sed 's/\.deb12+/~deb12+/' > /tmp/release.sums
cd debs
same=0 diff=0
while read -r sum name; do
  if [ "$(sha256sum "$name" | cut -c1-64)" = "$sum" ]; then
    echo "SAME  $name"; same=$((same + 1))
  else
    echo "DIFF  $name"; diff=$((diff + 1))
  fi
done < /tmp/release.sums
echo "$same identical, $diff different"
[ "$same" -gt 0 ] && [ "$diff" -eq 0 ]
