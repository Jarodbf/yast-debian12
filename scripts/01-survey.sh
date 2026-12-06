#!/bin/bash
# Step 1 — survey of Debian 12 for the YaST port.
# Run in the debian:12 container (root): bash /work/scripts/01-survey.sh
# Full report: /work/logs/01-survey.txt
set -u

WORK=/work
SRC=$WORK/src
LOG=$WORK/logs/01-survey.txt
BRANCH=SLE-15-SP6
mkdir -p "$SRC" "$WORK/logs"
exec > >(tee "$LOG") 2>&1

section() { printf '\n===== %s =====\n' "$*"; }

section "System"
cat /etc/debian_version; uname -m; date -u

section "Base tools"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq git ca-certificates >/dev/null && echo "git + ca-certificates OK"

# Repositories: those of the plan + two required ones found in the yast2 .spec:
#  - yast-ycp-ui-bindings (Requires yast2-ycp-ui-bindings: UI <-> libyui bridge)
#  - yast-devtools        (BuildRequires: YaST build macros/rake)
REPOS="
yast/yast-network
yast/yast-core
yast/yast-ruby-bindings
yast/yast-yast2
yast/yast-ycp-ui-bindings
yast/yast-devtools
libyui/libyui
"

section "Cloning (branch $BRANCH, fallback if missing)"
: > "$SRC/MANIFEST.txt"
for r in $REPOS; do
  name=${r#*/}
  url=https://github.com/$r.git
  if [ -d "$SRC/$name/.git" ]; then
    echo "[already there] $name"
  elif git clone -q --depth 1 -b "$BRANCH" "$url" "$SRC/$name" 2>/dev/null; then
    echo "[ok] $name ($BRANCH)"
  else
    echo "[!!] $name: no $BRANCH branch. Available SLE/SP branches:"
    git ls-remote --heads "$url" | sed 's#.*refs/heads/##' | grep -iE 'sle|sp6|master' | tr '\n' ' '; echo
    continue
  fi
  b=$(git -C "$SRC/$name" rev-parse --abbrev-ref HEAD)
  c=$(git -C "$SRC/$name" rev-parse --short HEAD)
  printf '%-24s %-14s %s\n' "$name" "$b" "$c" >> "$SRC/MANIFEST.txt"
done
section "Manifest"
cat "$SRC/MANIFEST.txt"

section "Upstream versions (VERSION / .spec files)"
for d in "$SRC"/*/; do
  n=$(basename "$d")
  v=$(cat "$d/VERSION.cmake" 2>/dev/null | grep -oE '"[0-9]+"' | tr -d '"' | paste -sd. -)
  [ -z "$v" ] && v=$(grep -hE '^Version:' "$d"/package/*.spec "$d"/*/package/*.spec 2>/dev/null | head -1 | awk '{print $2}')
  echo "$n : ${v:-?}"
done

section "Debian 12 packages (apt candidate / installed)"
PKGS="
libyui16 libyui-dev libyui-ncurses16 libyui-ncurses-dev libyui-ncurses-pkg16 libyui-qt16
ruby ruby-dev rake bundler ruby-rspec ruby-nokogiri ruby-simpleidn ruby-cheetah
ruby-abstract-method ruby-cfa ruby-augeas ruby-fast-gettext ruby-gettext ruby-yard
augeas-lenses augeas-tools libaugeas-dev
hwinfo libhd-dev libhd21
cmake g++ make pkg-config autoconf automake libtool flex bison doxygen
libboost-dev libncurses-dev libncursesw5-dev libcrypt-dev libxcrypt-dev libjsoncpp-dev
ifupdown ifupdown2 iproute2 isc-dhcp-client ethtool resolvconf systemd-resolved
vlan bridge-utils ifenslave
"
printf '%-24s %-24s %s\n' PACKAGE CANDIDATE INSTALLED
for p in $PKGS; do
  cand=$(apt-cache policy "$p" 2>/dev/null | awk '/Candidate:/{print $2}')
  inst=$(apt-cache policy "$p" 2>/dev/null | awk '/Installed:/{print $2}')
  printf '%-24s %-24s %s\n' "$p" "${cand:-MISSING}" "${inst:--}"
done

section "Free search: libyui / yast / cfa / hwinfo"
apt-cache search --names-only 'libyui|yast|cfa|hwinfo|libhd' | sort

section "libyui-ncurses-dev (if available, ABI version)"
apt-cache show libyui-ncurses-dev 2>/dev/null | grep -E '^(Version|Depends|Source):' | head -5

section "BuildRequires / Requires of the SUSE .spec files"
for spec in "$SRC"/*/package/*.spec "$SRC"/libyui/*/package/*.spec; do
  [ -f "$spec" ] || continue
  echo "--- ${spec#$SRC/}"
  grep -hE '^(BuildRequires|Requires):' "$spec" | sed 's/[[:space:]]\+/ /g' | sort -u
done

section "Build systems"
for d in "$SRC"/*/ "$SRC"/libyui/*/; do
  n=${d#$SRC/}
  t=""
  [ -f "$d/CMakeLists.txt" ] && t="$t cmake"
  [ -f "$d/Makefile.cvs" ] || [ -f "$d/configure.ac" ] || [ -f "$d/configure.in.in" ] && t="$t autotools"
  [ -f "$d/Rakefile" ] && t="$t rake"
  [ -n "$t" ] && echo "$n :$t"
done

section "yast-network: SUSE dependencies to stub (overview)"
N=$SRC/yast-network/src
if [ -d "$N" ]; then
  for pat in 'Pkg.''PackageSystem' 'zypper' 'rpm ' 'wicked' 'netconfig' 'sysconfig' 'HOSTNAME' 'hwinfo' 'Y2Storage' 'Yast.import "Proxy"' 'Packages' 'SuSEFirewall' 'firewalld'; do
    printf '%-22s %5s occurrences\n' "$pat" "$(grep -rF "$pat" "$N" 2>/dev/null | wc -l)"
  done
  echo; echo "Distinct Yast.import:"
  grep -rhoE 'Yast\.import "[A-Za-z0-9_]+"' "$N" | sort | uniq -c | sort -rn
  echo; echo "Existing backends:"; ls "$N/lib/y2network/backends/" 2>/dev/null
fi

section "Ruby: 3.1 syntax (ruby -c) — only if ruby is installed"
if command -v ruby >/dev/null; then
  ruby -v
else
  echo "ruby missing (installed in step 2)"
fi

section "END"
echo "Report: $LOG"
