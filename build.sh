#!/bin/bash
# build.sh — construit le socle YaST pour Debian 12 et l'emballe en .deb (préfixe /usr).
#
# Usage (dans le conteneur, en root) :
#   bash /work/build.sh <étape> [<étape>...]
#
# Étapes, dans l'ordre :
#   deps            dépendances apt + gems + clone des dépôts complémentaires
#   libyui          libyui (cœur)                       -> libyui-deb12
#   libyui-ncurses  backend ncurses                     -> libyui-ncurses-deb12
#   devtools        yast-devtools (y2tool, macros autotools) -> yast2-devtools-deb12
#   core            yast-core (interpréteur, agents SCR)     -> yast2-core-deb12
#   ycp-ui-bindings pont UI YaST <-> libyui (py2UI)         -> yast2-ycp-ui-bindings-deb12
#   ruby-bindings   intégration Ruby (yastx, y2start)       -> yast2-ruby-bindings-deb12
#   hardware-detection agent SCR .probe (libhd de Debian) -> yast2-hardware-detection-deb12
#   gems            gems absentes de Debian (cfa, cheetah, abstract_method) -> ruby-*-deb12
#   yast2           bibliothèque yast2 (modules Ruby communs) -> yast2-deb12
#   smoke           test rapide sans UI : Ruby -> YaST -> SCR -> agent .probe
#   storage-compat  remplacement minimal de yast2-storage-ng   -> yast2-storage-compat-deb12
#   network         yast2-network                           -> yast2-network-deb12
#   network-test    tests rspec des backends ifupdown et NetworkManager
#
# Organisation :
#   /work/src/<dépôt>     sources git (patchées, versionnées)
#   /build/<dépôt>        copie de travail + répertoires build/ (disque du conteneur, rapide)
#   /build/stage/<paquet> arborescence installée (DESTDIR) servant à fabriquer le .deb
#   /work/debs/           .deb produits
#   /work/logs/build-<étape>.log
set -euo pipefail

WORK=/work
SRC=$WORK/src
B=/build
STAGE=$B/stage
DEBS=$WORK/debs
LOGS=$WORK/logs
BRANCH=SLE-15-SP6
DEBREV="~deb12+2"            # suffixe de version Debian de nos paquets
MAINT="YaST Debian 12 port <root@localhost>"
JOBS=$(nproc)

export DEBIAN_FRONTEND=noninteractive
export CMAKE_INSTALL_PREFIX=/usr   # libyui lit cette variable d'environnement

mkdir -p "$B" "$STAGE" "$DEBS" "$LOGS"

log() { printf '\n>>> %s\n' "$*"; }

# --------------------------------------------------------------------------
# Outils communs
# --------------------------------------------------------------------------

# Copie /work/src/<dépôt> vers /build/<dépôt> (sans .git ; les build/ sont conservés).
sync_src() {
  rsync -a --delete --exclude .git --exclude build/ "$SRC/$1/" "$B/$1/"
}

# Version depuis un VERSION.cmake (MAJOR.MINOR.PATCH).
cmake_version() {
  local f=$1
  local ma mi pa
  ma=$(sed -nE 's/.*VERSION_MAJOR *"([0-9]+)".*/\1/p' "$f")
  mi=$(sed -nE 's/.*VERSION_MINOR *"([0-9]+)".*/\1/p' "$f")
  pa=$(sed -nE 's/.*VERSION_PATCH *"([0-9]+)".*/\1/p' "$f")
  echo "$ma.$mi.$pa"
}

# Construction CMake hors source dans <dir>/build, installation dans $STAGE/<pkg>.
cmake_build() {
  local dir=$1 pkg=$2; shift 2
  mkdir -p "$dir/build"
  ( cd "$dir/build"
    cmake .. -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_BUILD_TYPE=RelWithDebInfo "$@"
    make -j"$JOBS"
    rm -rf "${STAGE:?}/$pkg"
    make install DESTDIR="$STAGE/$pkg" )
}

# Liste des fichiers ELF d'une arborescence.
elf_files() {
  find "$1" -type f ! -path '*/DEBIAN/*' -print0 |
    while IFS= read -r -d '' f; do
      file -b "$f" | grep -q '^ELF' && printf '%s\n' "$f"
    done
}

# Licence et origine de chaque paquet (fichier copyright)
declare -A PKG_LICENSE=(
  [libyui-deb12]="LGPL-2.1-only OR LGPL-3.0-only|https://github.com/libyui/libyui"
  [libyui-ncurses-deb12]="LGPL-2.1-only OR LGPL-3.0-only|https://github.com/libyui/libyui"
  [yast2-core-deb12]="GPL-2.0-or-later|https://github.com/yast/yast-core"
  [yast2-devtools-deb12]="GPL-2.0-or-later|https://github.com/yast/yast-devtools"
  [yast2-hardware-detection-deb12]="GPL-2.0-or-later|https://github.com/yast/yast-hardware-detection"
  [yast2-ycp-ui-bindings-deb12]="GPL-2.0-only|https://github.com/yast/yast-ycp-ui-bindings"
  [yast2-ruby-bindings-deb12]="GPL-2.0-only|https://github.com/yast/yast-ruby-bindings"
  [yast2-deb12]="GPL-2.0-only|https://github.com/yast/yast-yast2"
  [yast2-network-deb12]="GPL-2.0-only|https://github.com/yast/yast-network"
  [yast2-storage-compat-deb12]="GPL-2.0-only|port Debian 12 de YaST (compat/y2storage)"
  [ruby-cfa-deb12]="LGPL-3.0-only|https://rubygems.org/gems/cfa"
  [ruby-cheetah-deb12]="MIT|https://rubygems.org/gems/cheetah"
  [ruby-abstract-method-deb12]="MIT|https://rubygems.org/gems/abstract_method"
)

# Finition d'un paquet (règles Debian, vérifiées par lintian) : binaires allégés,
# droits, pages de manuel compressées, copyright et changelog, sans fichiers git
tidy_package() {
  local pkg=$1 ver=$2 root=$STAGE/$1
  local doc=$root/usr/share/doc/$pkg f
  find "$root" -name .gitignore -delete
  while IFS= read -r f; do
    case "$f" in
      *.so | *.so.*) strip --strip-unneeded --remove-section=.comment --remove-section=.note "$f"
                     chmod 0644 "$f" ;;
      *.o | *.a) ;;
      *) strip --strip-unneeded --remove-section=.comment --remove-section=.note "$f" ;;
    esac
  done < <(elf_files "$root")
  # exécutable mais ni ELF ni script : bit x retiré
  find "$root" -type f -perm /111 ! -path '*/DEBIAN/*' -print0 |
    while IFS= read -r -d '' f; do
      [ "$(head -c2 "$f")" = "#!" ] && continue
      file -b "$f" | grep -q '^ELF' && continue
      chmod a-x "$f"
    done
  find "$root" -type f ! -path '*/DEBIAN/*' -perm 0444 -exec chmod 0644 {} +
  if [ -d "$root/usr/share/man" ]; then
    find "$root/usr/share/man" -type f ! -name '*.gz' -exec gzip -9n {} +
    # liens vers une page compressée : yast.8 -> yast2.8 devient yast.8.gz -> yast2.8.gz
    find "$root/usr/share/man" -type l ! -name '*.gz' -print0 |
      while IFS= read -r -d '' f; do
        local target; target=$(readlink "$f")
        [ -e "$(dirname "$f")/$target.gz" ] || continue
        ln -sf "$target.gz" "$f.gz" && rm -f "$f"
      done
  fi
  mkdir -p "$doc"
  if [ ! -f "$doc/copyright" ]; then
    local entry=${PKG_LICENSE[$pkg]:-"GPL-2.0-only|https://github.com/yast"}
    local lic=${entry%%|*} src=${entry#*|}
    {
      echo "Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/"
      echo "Upstream-Name: ${pkg%-deb12}"
      echo "Source: $src"
      echo
      echo "Files: *"
      echo "Copyright: SUSE LLC and contributors"
      echo "License: $lic"
      case "$lic" in
        LGPL-2.1*) echo " On Debian systems, see /usr/share/common-licenses/LGPL-2.1 and LGPL-3." ;;
        LGPL-3*)   echo " On Debian systems, see /usr/share/common-licenses/LGPL-3." ;;
        GPL-2*)    echo " On Debian systems, see /usr/share/common-licenses/GPL-2." ;;
      esac
    } > "$doc/copyright"
  fi
  {
    echo "$pkg ($ver) bookworm; urgency=medium"
    echo
    echo "  * Port Debian 12 de la branche SUSE $BRANCH (voir PORTING.md)."
    echo
    echo " -- $MAINT  $(date -R -d "@${SOURCE_DATE_EPOCH:-$(date +%s)}")"
  } | gzip -9n > "$doc/changelog.gz"
  chmod 0644 "$doc/copyright" "$doc/changelog.gz"
}

# make_deb <paquet> <version> <description> [<Depends supplémentaires>]
# - Depends calculés par dpkg-shlibdeps + dépendances explicites
# - fichier DEBIAN/shlibs généré pour les bibliothèques à SONAME
# - trigger ldconfig
make_deb() {
  local pkg=$1 ver=$2 desc=$3 extra=${4:-}
  local root=$STAGE/$pkg
  local deb=$DEBS/${pkg}_${ver}_amd64.deb
  mkdir -p "$root/DEBIAN"
  tidy_package "$pkg" "$ver"

  local elfs shdeps=""
  mapfile -t elfs < <(elf_files "$root")
  if [ ${#elfs[@]} -gt 0 ]; then
    local tmp; tmp=$(mktemp -d)
    mkdir "$tmp/debian"
    printf 'Source: %s\n\nPackage: %s\nArchitecture: any\n' "$pkg" "$pkg" > "$tmp/debian/control"
    # bibliothèques privées du paquet lui-même
    local libdirs=()
    while IFS= read -r d; do libdirs+=("-l$d"); done < <(printf '%s\n' "${elfs[@]}" | xargs -n1 dirname | sort -u)
    shdeps=$(cd "$tmp" && dpkg-shlibdeps -O --ignore-missing-info "${libdirs[@]}" -e"${elfs[@]}" |
             sed -n 's/^shlibs:Depends=//p')
    rm -rf "$tmp"

    # shlibs : "<nom> <soversion> <paquet> (>= <version>)"
    : > "$root/DEBIAN/shlibs"
    for f in "${elfs[@]}"; do
      local so
      so=$(objdump -p "$f" 2>/dev/null | awk '/SONAME/{print $2}')
      [[ $so =~ ^(.+)\.so\.([0-9]+)$ ]] || continue
      echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]} $pkg (>= $ver)" >> "$root/DEBIAN/shlibs"
    done
    sort -u -o "$root/DEBIAN/shlibs" "$root/DEBIAN/shlibs"
    [ -s "$root/DEBIAN/shlibs" ] || rm -f "$root/DEBIAN/shlibs"
    echo "activate-noawait ldconfig" > "$root/DEBIAN/triggers"
  fi

  # dépendances explicites d'abord : elles priment sur celles de dpkg-shlibdeps pour un même paquet
  local depends
  depends=$(printf '%s\n' "$extra" "$shdeps" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | grep -v '^$' |
            grep -v "^$pkg\b" | awk '!seen[$1]++' | paste -sd, - | sed 's/,/, /g' || true)

  {
    echo "Package: $pkg"
    echo "Version: $ver"
    echo "Architecture: amd64"
    echo "Maintainer: $MAINT"
    echo "Installed-Size: $(du -sk --exclude=DEBIAN "$root" | cut -f1)"
    [ -n "$depends" ] && echo "Depends: $depends"
    echo "Section: admin"
    echo "Priority: optional"
    echo "Description: $desc"
    echo " Port Debian 12 de la branche SUSE $BRANCH (voir PORTING.md)."
  } > "$root/DEBIAN/control"

  dpkg-deb --root-owner-group --build "$root" "$deb" >/dev/null
  log "paquet : $deb"
  dpkg-deb -f "$deb" Package Version Depends
}

# Version depuis package/*.spec (dépôts YaST).
spec_version() {
  sed -nE 's/^Version:[[:space:]]+([^[:space:]]+).*/\1/p' "$1"/package/*.spec | head -1
}

# Construction autotools YaST dans /build/<dépôt> (en place : y2automake ne gère pas VPATH),
# installation dans $STAGE/<pkg>. Les fichiers générés sont conservés entre deux appels.
autotools_build() {
  local dir=$1 pkg=$2; shift 2
  ( cd "$dir"
    if [ ! -x configure ]; then
      if [ -x build-tools/scripts/y2autoconf ]; then
        make -f Makefile.cvs all          # yast-devtools s'amorce avec ses propres scripts
      else
        y2tool y2autoconf
        y2tool y2automake
        autoreconf --force --install
      fi
    fi
    [ -f Makefile ] || ./configure --prefix=/usr --libdir=/usr/lib \
        --sysconfdir=/etc --localstatedir=/var \
        --disable-debug --disable-silent-rules "$@"
    make -j"$JOBS"
    rm -rf "${STAGE:?}/$pkg"
    make install DESTDIR="$STAGE/$pkg" )
}

# Copie sans --delete (garde configure, Makefile, *.o générés en place).
sync_src_keep() {
  rsync -a --exclude .git "$SRC/$1/" "$B/$1/"
}

install_deb() {
  apt-get install -y --reinstall --allow-downgrades "$1"
}

# --------------------------------------------------------------------------
# Étapes
# --------------------------------------------------------------------------

step_deps() {
  log "apt : dépendances de build"
  apt-get update -qq
  apt-get install -y --no-install-recommends \
    build-essential cmake pkg-config file rsync dpkg-dev git ca-certificates \
    libboost-dev libboost-test-dev libncurses-dev \
    autoconf automake libtool flex libfl-dev bison gettext dejagnu doxygen \
    xsltproc docbook-xsl docbook-xml libxml-writer-perl \
    ruby ruby-dev rake ruby-rspec ruby-nokogiri ruby-simpleidn ruby-augeas \
    ruby-fast-gettext ruby-gettext \
    augeas-lenses augeas-tools libaugeas-dev hwinfo libhd-dev \
    locales tmux

  log "locale C.UTF-8 / fr_FR.UTF-8 (ncurses a besoin d'UTF-8)"
  sed -i 's/^# *\(fr_FR.UTF-8\)/\1/' /etc/locale.gen
  locale-gen

  log "gems absentes de Debian 12"
  gem install --no-document cfa cheetah abstract_method yast-rake packaging_rake_tasks
  gem list --local | grep -E '^(cfa|cheetah|abstract_method|yast-rake|packaging_rake_tasks|ruby-augeas|fast_gettext) ' \
    | tee "$LOGS/gems-versions.txt"

  log "dépôts complémentaires"
  local r
  for r in yast/yast-hardware-detection; do
    local name=${r#*/}
    if [ ! -d "$SRC/$name/.git" ]; then
      git clone -q --depth 1 -b "$BRANCH" "https://github.com/$r.git" "$SRC/$name"
      printf '%-24s %-14s %s\n' "$name" "$BRANCH" "$(git -C "$SRC/$name" rev-parse --short HEAD)" >> "$SRC/MANIFEST.txt"
    fi
    echo "[ok] $name"
  done
}

step_libyui() {
  sync_src libyui
  local ver; ver=$(cmake_version "$B/libyui/VERSION.cmake")$DEBREV
  # WERROR=OFF : GCC 12 émet des avertissements inconnus de GCC 7 (SLE 15) -> ne pas casser le build
  cmake_build "$B/libyui/libyui" libyui-deb12 \
    -DWERROR=OFF -DBUILD_EXAMPLES=OFF -DBUILD_DOC=OFF
  make_deb libyui-deb12 "$ver" "libyui - bibliothèque d'interface YaST (cœur, en-têtes inclus)"
  install_deb "$DEBS/libyui-deb12_${ver}_amd64.deb"
}

step_libyui-ncurses() {
  sync_src libyui
  local ver; ver=$(cmake_version "$B/libyui/VERSION.cmake")$DEBREV
  # libyui-ncurses compile contre ../../libyui/build/src : libyui doit être construit dans /build
  [ -d "$B/libyui/libyui/build/src" ] || { echo "Lancer d'abord l'étape libyui"; exit 1; }
  cmake_build "$B/libyui/libyui-ncurses" libyui-ncurses-deb12 \
    -DWERROR=OFF -DBUILD_DOC=OFF
  make_deb libyui-ncurses-deb12 "$ver" "libyui - backend ncurses (mode texte)" \
    "libyui-deb12 (= $ver)"
  install_deb "$DEBS/libyui-ncurses-deb12_${ver}_amd64.deb"
}

step_devtools() {
  sync_src_keep yast-devtools
  local ver; ver=$(spec_version "$B/yast-devtools")$DEBREV
  autotools_build "$B/yast-devtools" yast2-devtools-deb12
  make_deb yast2-devtools-deb12 "$ver" "YaST - outils de développement (y2tool, macros autotools/CMake)" \
    "autoconf, automake, libtool, pkg-config, gettext, perl, libxml-writer-perl"
  install_deb "$DEBS/yast2-devtools-deb12_${ver}_amd64.deb"
}

step_core() {
  sync_src_keep yast-core
  local ver; ver=$(spec_version "$B/yast-core")$DEBREV
  command -v y2tool >/dev/null || { echo "Lancer d'abord l'étape devtools"; exit 1; }
  autotools_build "$B/yast-core" yast2-core-deb12
  make_deb yast2-core-deb12 "$ver" "YaST - cœur (interpréteur YCP, WFM, agents SCR, en-têtes inclus)" \
    "perl, ruby"
  install_deb "$DEBS/yast2-core-deb12_${ver}_amd64.deb"
}

step_ycp-ui-bindings() {
  sync_src_keep yast-ycp-ui-bindings
  local ver; ver=$(spec_version "$B/yast-ycp-ui-bindings")$DEBREV
  autotools_build "$B/yast-ycp-ui-bindings" yast2-ycp-ui-bindings-deb12
  make_deb yast2-ycp-ui-bindings-deb12 "$ver" "YaST - liaison entre l'interpréteur YaST et libyui (en-têtes inclus)" \
    "yast2-core-deb12, libyui-deb12"
  install_deb "$DEBS/yast2-ycp-ui-bindings-deb12_${ver}_amd64.deb"
}

step_ruby-bindings() {
  sync_src yast-ruby-bindings
  local ver; ver=$(spec_version "$B/yast-ruby-bindings")$DEBREV
  # -DLIB=lib : comme le .spec SUSE (-DLIB=%{_lib}) ; YastCommon.cmake choisirait lib64 sinon.
  # CMAKE_MODULE_PATH : FindYast.cmake est installé par devtools dans /usr/share/cmake/Modules,
  # qui est le CMAKE_ROOT de SUSE mais pas celui de Debian (/usr/share/cmake-3.25).
  cmake_build "$B/yast-ruby-bindings" yast2-ruby-bindings-deb12 \
    -DLIB=lib -DCMAKE_SKIP_RPATH=1 \
    -DCMAKE_MODULE_PATH="$B/yast-ruby-bindings/cmake/modules;/usr/share/cmake/Modules"
  make_deb yast2-ruby-bindings-deb12 "$ver" "YaST - intégration Ruby (modules Yast::, y2start)" \
    "ruby, ruby3.1, ruby-fast-gettext, yast2-core-deb12, yast2-ycp-ui-bindings-deb12"
  install_deb "$DEBS/yast2-ruby-bindings-deb12_${ver}_amd64.deb"
}

step_hardware-detection() {
  sync_src_keep yast-hardware-detection
  local ver; ver=$(spec_version "$B/yast-hardware-detection")$DEBREV
  autotools_build "$B/yast-hardware-detection" yast2-hardware-detection-deb12
  make_deb yast2-hardware-detection-deb12 "$ver" "YaST - agent SCR .probe (détection matérielle via libhd/hwinfo)" \
    "yast2-core-deb12, hwinfo"
  install_deb "$DEBS/yast2-hardware-detection-deb12_${ver}_amd64.deb"
}

step_yast2() {
  sync_src yast-yast2
  local ver; ver=$(spec_version "$B/yast-yast2")$DEBREV
  rm -rf "${STAGE:?}/yast2-deb12"
  # répertoires créés par le %install du .spec SUSE
  local d
  for d in usr/share/YaST2/{clients,desktop,images,locale,modules,scrconf,data,include,lib,schema/control/rnc,schema/autoyast/rnc} \
           usr/lib/YaST2/bin var/lib/YaST2/hooks var/log/YaST2 etc/YaST2; do
    mkdir -p "$STAGE/yast2-deb12/$d"
  done
  ( cd "$B/yast-yast2" && rake install DESTDIR="$STAGE/yast2-deb12" )
  # Pas de liens /sbin/yast* : Debian 12 a /usr fusionné (/sbin -> /usr/sbin).
  # Purge : journaux et données d'exécution de YaST retirés (règle Debian 10.8)
  mkdir -p "$STAGE/yast2-deb12/DEBIAN"
  cat > "$STAGE/yast2-deb12/DEBIAN/postrm" <<'EOS'
#!/bin/sh
set -e
if [ "$1" = purge ]; then
  rm -rf /var/log/YaST2 /var/lib/YaST2
fi
EOS
  chmod 0755 "$STAGE/yast2-deb12/DEBIAN/postrm"
  make_deb yast2-deb12 "$ver" "YaST - bibliothèque yast2 (modules communs, scripts yast/yast2)" \
    "yast2-ruby-bindings-deb12, yast2-ycp-ui-bindings-deb12, yast2-hardware-detection-deb12, libyui-ncurses-deb12, ruby-abstract-method-deb12, ruby-cheetah-deb12, ruby-cfa-deb12, augeas-lenses, ruby-augeas, ruby-nokogiri, ruby-simpleidn, gpg"
  install_deb "$DEBS/yast2-deb12_${ver}_amd64.deb"
}

# Gems Ruby absentes de Debian 12 (installées par "gem install" à l'étape deps) :
# emballées en .deb pour qu'"apt install" suffise sur une machine neuve.
# gem_deb <gem> <paquet> <description> [<Depends>]
gem_deb() {
  local gem=$1 pkg=$2 desc=$3 deps=${4:-ruby}
  local dir ver vendor
  dir=$(ruby -e "print Gem::Specification.find_by_name('$gem').full_gem_path")
  ver=$(ruby -e "print Gem::Specification.find_by_name('$gem').version")$DEBREV
  vendor=$(ruby -rrbconfig -e 'print RbConfig::CONFIG["vendorlibdir"]')
  rm -rf "${STAGE:?}/$pkg"
  mkdir -p "$STAGE/$pkg$vendor" "$STAGE/$pkg/usr/share/doc/$pkg"
  cp -r "$dir/lib/." "$STAGE/$pkg$vendor/"
  # VERSION = File.read(".../VERSION") : le fichier VERSION est à la racine de la gem,
  # hors de lib/ -> version écrite en dur (comme gem2deb)
  local gver; gver=$(ruby -e "print Gem::Specification.find_by_name('$gem').version")
  { grep -rlE 'VERSION = File\.read\(' "$STAGE/$pkg$vendor" || true; } | xargs -r sed -i -E \
    "s/VERSION = File\.read\(.*\)\.strip/VERSION = \"$gver\"/"
  local f
  for f in LICENSE COPYING; do
    [ -f "$dir/$f" ] && cp "$dir/$f" "$STAGE/$pkg/usr/share/doc/$pkg/copyright"
  done
  chmod -R u=rwX,go=rX "$STAGE/$pkg"
  make_deb "$pkg" "$ver" "$desc" "$deps"
  install_deb "$DEBS/${pkg}_${ver}_amd64.deb"
}

step_gems() {
  gem_deb abstract_method ruby-abstract-method-deb12 "Ruby - gem abstract_method (méthodes abstraites, utilisée par YaST)"
  gem_deb cheetah ruby-cheetah-deb12 "Ruby - gem cheetah (exécution de commandes, utilisée par YaST)" \
    "ruby, ruby-abstract-method-deb12"
  gem_deb cfa ruby-cfa-deb12 "Ruby - gem cfa (modèles de fichiers de configuration via Augeas, utilisée par YaST)" \
    "ruby, ruby-augeas"
}

step_storage-compat() {
  local pkg=yast2-storage-compat-deb12 ver="0.1$DEBREV"
  local vendor; vendor=$(ruby -rrbconfig -e 'print RbConfig::CONFIG["vendorlibdir"]')
  rm -rf "${STAGE:?}/$pkg"
  install -D -m 644 "$WORK/compat/y2storage/lib/y2storage.rb" "$STAGE/$pkg$vendor/y2storage.rb"
  make_deb "$pkg" "$ver" "YaST - remplacement minimal de yast2-storage-ng (racine réseau ou non)" \
    "ruby"
  install_deb "$DEBS/${pkg}_${ver}_amd64.deb"
}

step_network() {
  sync_src yast-network
  local ver; ver=$(spec_version "$B/yast-network")$DEBREV
  rm -rf "${STAGE:?}/yast2-network-deb12"
  ( cd "$B/yast-network" && rake install DESTDIR="$STAGE/yast2-network-deb12" )
  make_deb yast2-network-deb12 "$ver" "YaST - configuration du réseau" \
    "yast2-deb12, yast2-storage-compat-deb12, augeas-lenses, hwinfo, iproute2, ifupdown, ethtool"
  install_deb "$DEBS/yast2-network-deb12_${ver}_amd64.deb"
}

# Tests rspec du backend ifupdown (dans l'arbre de build, sans installation)
step_network-test() {
  sync_src yast-network
  # test_helper.rb force LANG=en_US.UTF-8
  if ! locale -a 2>/dev/null | grep -qi '^en_US.utf8$'; then
    sed -i 's/^# *\(en_US.UTF-8\)/\1/' /etc/locale.gen
    locale-gen
  fi
  # les tests YaST s'appellent *_test.rb (rspec ne cherche que *_spec.rb par défaut)
  ( cd "$B/yast-network" && rspec --format documentation test/y2network/ifupdown/*_test.rb test/y2network/backends/ifupdown_test.rb \
      test/y2network/network_manager/*_test.rb test/y2network/network_manager/connection_config_writers/*_test.rb )
}

step_smoke() {
  ruby -e '
    require "yast"
    Yast.import "Arch"
    Yast.import "String"
    puts "Yast::Arch.architecture : #{Yast::Arch.architecture}"
    puts "String.CutBlanks        : [#{Yast::String.CutBlanks("  ok  ")}]"
    size = Yast::SCR.Read(Yast::Path.new(".target.size"), "/etc/hostname")
    puts "SCR .target.size        : #{size}"
    cards = Yast::SCR.Read(Yast::Path.new(".probe.netcard")) || []
    puts "SCR .probe.netcard      : #{cards.size} carte(s)"
    cards.each { |c| puts "   - #{c["dev_name"]} #{c["model"]}" }
  '
}

# --------------------------------------------------------------------------

[ $# -gt 0 ] || { sed -n '2,21p' "$0"; exit 1; }
for s in "$@"; do
  declare -F "step_$s" >/dev/null || { echo "Étape inconnue : $s"; exit 1; }
done
for s in "$@"; do
  log "=============== étape $s ==============="
  set +e
  ( set -e; "step_$s" ) 2>&1 | tee "$LOGS/build-$s.log"
  rc=${PIPESTATUS[0]}
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "!!! étape $s en échec (code $rc) — voir $LOGS/build-$s.log"
    exit "$rc"
  fi
  echo "=== étape $s : OK ==="
done
