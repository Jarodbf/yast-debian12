#!/bin/bash
# Étape 1 — état des lieux Debian 12 pour le portage YaST.
# À lancer dans le conteneur debian:12 (root) : bash /work/scripts/01-etat-des-lieux.sh
# Rapport complet : /work/logs/01-etat-des-lieux.txt
set -u

WORK=/work
SRC=$WORK/src
LOG=$WORK/logs/01-etat-des-lieux.txt
BRANCH=SLE-15-SP6
mkdir -p "$SRC" "$WORK/logs"
exec > >(tee "$LOG") 2>&1

section() { printf '\n===== %s =====\n' "$*"; }

section "Système"
cat /etc/debian_version; uname -m; date -u

section "Outils de base"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq git ca-certificates >/dev/null && echo "git + ca-certificates OK"

# Dépôts : ceux du plan + deux indispensables découverts dans le .spec de yast2 :
#  - yast-ycp-ui-bindings (Requires yast2-ycp-ui-bindings : pont UI <-> libyui)
#  - yast-devtools        (BuildRequires : macros/rake de build YaST)
REPOS="
yast/yast-network
yast/yast-core
yast/yast-ruby-bindings
yast/yast-yast2
yast/yast-ycp-ui-bindings
yast/yast-devtools
libyui/libyui
"

section "Clonage (branche $BRANCH, repli si absente)"
: > "$SRC/MANIFEST.txt"
for r in $REPOS; do
  name=${r#*/}
  url=https://github.com/$r.git
  if [ -d "$SRC/$name/.git" ]; then
    echo "[déjà là] $name"
  elif git clone -q --depth 1 -b "$BRANCH" "$url" "$SRC/$name" 2>/dev/null; then
    echo "[ok] $name ($BRANCH)"
  else
    echo "[!!] $name : pas de branche $BRANCH. Branches SLE/SP disponibles :"
    git ls-remote --heads "$url" | sed 's#.*refs/heads/##' | grep -iE 'sle|sp6|master' | tr '\n' ' '; echo
    continue
  fi
  b=$(git -C "$SRC/$name" rev-parse --abbrev-ref HEAD)
  c=$(git -C "$SRC/$name" rev-parse --short HEAD)
  printf '%-24s %-14s %s\n' "$name" "$b" "$c" >> "$SRC/MANIFEST.txt"
done
section "Manifeste"
cat "$SRC/MANIFEST.txt"

section "Versions upstream (fichiers VERSION / .spec)"
for d in "$SRC"/*/; do
  n=$(basename "$d")
  v=$(cat "$d/VERSION.cmake" 2>/dev/null | grep -oE '"[0-9]+"' | tr -d '"' | paste -sd. -)
  [ -z "$v" ] && v=$(grep -hE '^Version:' "$d"/package/*.spec "$d"/*/package/*.spec 2>/dev/null | head -1 | awk '{print $2}')
  echo "$n : ${v:-?}"
done

section "Paquets Debian 12 (candidat apt / installé)"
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
printf '%-24s %-24s %s\n' PAQUET CANDIDAT INSTALLÉ
for p in $PKGS; do
  cand=$(apt-cache policy "$p" 2>/dev/null | awk '/Candidate:/{print $2}')
  inst=$(apt-cache policy "$p" 2>/dev/null | awk '/Installed:/{print $2}')
  printf '%-24s %-24s %s\n' "$p" "${cand:-ABSENT}" "${inst:--}"
done

section "Recherche libre : libyui / yast / cfa / hwinfo"
apt-cache search --names-only 'libyui|yast|cfa|hwinfo|libhd' | sort

section "Contenu de libyui-ncurses-dev (si dispo, version de l'ABI)"
apt-cache show libyui-ncurses-dev 2>/dev/null | grep -E '^(Version|Depends|Source):' | head -5

section "BuildRequires / Requires des .spec SUSE"
for spec in "$SRC"/*/package/*.spec "$SRC"/libyui/*/package/*.spec; do
  [ -f "$spec" ] || continue
  echo "--- ${spec#$SRC/}"
  grep -hE '^(BuildRequires|Requires):' "$spec" | sed 's/[[:space:]]\+/ /g' | sort -u
done

section "Systèmes de build"
for d in "$SRC"/*/ "$SRC"/libyui/*/; do
  n=${d#$SRC/}
  t=""
  [ -f "$d/CMakeLists.txt" ] && t="$t cmake"
  [ -f "$d/Makefile.cvs" ] || [ -f "$d/configure.ac" ] || [ -f "$d/configure.in.in" ] && t="$t autotools"
  [ -f "$d/Rakefile" ] && t="$t rake"
  [ -n "$t" ] && echo "$n :$t"
done

section "yast-network : dépendances SUSE à stubber (aperçu)"
N=$SRC/yast-network/src
if [ -d "$N" ]; then
  for pat in 'Pkg.''PackageSystem' 'zypper' 'rpm ' 'wicked' 'netconfig' 'sysconfig' 'HOSTNAME' 'hwinfo' 'Y2Storage' 'Yast.import "Proxy"' 'Packages' 'SuSEFirewall' 'firewalld'; do
    printf '%-22s %5s occurrences\n' "$pat" "$(grep -rF "$pat" "$N" 2>/dev/null | wc -l)"
  done
  echo; echo "Yast.import distincts :"
  grep -rhoE 'Yast\.import "[A-Za-z0-9_]+"' "$N" | sort | uniq -c | sort -rn
  echo; echo "Backends existants :"; ls "$N/lib/y2network/backends/" 2>/dev/null
fi

section "Ruby : syntaxe 3.1 (ruby -c) — seulement si ruby installé"
if command -v ruby >/dev/null; then
  ruby -v
else
  echo "ruby absent (sera installé à l'étape 2)"
fi

section "FIN"
echo "Rapport : $LOG"
