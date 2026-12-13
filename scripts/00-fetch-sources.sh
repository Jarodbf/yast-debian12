#!/bin/bash
# Fetches the YaST sources into src/, at the exact commits the published packages were built from.
#
#   bash scripts/00-fetch-sources.sh        (from the project folder, before build.sh)
#
# Components patched for Debian come from the debian12 branch of the forks; the other ones are
# used unchanged from the upstream SLE-15-SP6 branch. Existing src/<repo> folders are left alone.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p src

#      folder                   repository                              branch       commit
SOURCES="
libstorage-ng            https://github.com/Jarodbf/libstorage-ng          debian12    19767ef670541c05baa1cd606044cdd598befff0
libyui                   https://github.com/libyui/libyui                  SLE-15-SP6  78f246a8ec45afb4f45700799ca50c9f4a5bb6ea
yast-core                https://github.com/yast/yast-core                 SLE-15-SP6  e9f082f29b7c2b1502a0ba7cab195580cbda84f7
yast-country             https://github.com/Jarodbf/yast-country           debian12    7349cc6ad8e6c9abb47bf648e6abd744c10b49a9
yast-devtools            https://github.com/Jarodbf/yast-devtools          debian12    84670e0cdd4518810064678b13c2216bde1b6481
yast-hardware-detection  https://github.com/yast/yast-hardware-detection   SLE-15-SP6  eb98f32275d71eabb65ea8a520aabb25c95cf5f3
yast-journal             https://github.com/Jarodbf/yast-journal           debian12    30f9bf81ddf3f2e278dbffabd2c29122101782ad
yast-services-manager    https://github.com/yast/yast-services-manager     SLE-15-SP6  1d3637f2500dc57fa1c8d76372673cbf8b30fd59
yast-storage-ng          https://github.com/Jarodbf/yast-storage-ng        debian12    dbdf19dea46afe18ae718ca5907e7a086d142c9a
yast-network             https://github.com/Jarodbf/yast-network           debian12    3d0a4e60a91d43deb948b8f75f1b52e4127d8bb3
yast-ntp-client          https://github.com/Jarodbf/yast-ntp-client        debian12    9cb9637e6eb16a47ccc371d8f5a2528e31616b03
yast-ruby-bindings       https://github.com/Jarodbf/yast-ruby-bindings     debian12    f8f0d2a29f781f3376c970455d9ec34e527ebf98
yast-yast2               https://github.com/Jarodbf/yast-yast2             debian12    f912be86c9d529a214f7fe4554ec551fac614efd
yast-ycp-ui-bindings     https://github.com/yast/yast-ycp-ui-bindings      SLE-15-SP6  b996152e119f28f6a32768e3666d63db7b6575d0
"

echo "$SOURCES" | while read -r name url branch commit; do
  [ -n "$name" ] || continue
  if [ -d "src/$name/.git" ]; then
    echo "[kept]  src/$name"
    continue
  fi
  # no CRLF conversion (Git for Windows): the files go as they are into the packages
  git -c core.autocrlf=false clone -q -c core.autocrlf=false -b "$branch" "$url.git" "src/$name"
  git -C "src/$name" -c advice.detachedHead=false checkout -q "$commit"
  git -C "src/$name" checkout -q -B "$branch"
  printf '%-24s %-11s %s\n' "$name" "$branch" "${commit:0:7}" >> src/MANIFEST.txt
  echo "[ok]    src/$name ($branch, ${commit:0:7})"
done
