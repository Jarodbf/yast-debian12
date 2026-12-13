#!/bin/bash
# build.sh — builds the YaST foundation for Debian 12 and packages it as .deb files (prefix /usr).
#
# Usage (in the container, as root):
#   bash /work/build.sh <step> [<step>...]
#
# Steps, in order:
#   deps            apt dependencies + gems + clone of the extra repositories
#   libyui          libyui (core)                       -> libyui-deb12
#   libyui-ncurses  ncurses backend                     -> libyui-ncurses-deb12
#   devtools        yast-devtools (y2tool, autotools macros) -> yast2-devtools-deb12
#   core            yast-core (interpreter, SCR agents)     -> yast2-core-deb12
#   ycp-ui-bindings YaST UI <-> libyui bridge               -> yast2-ycp-ui-bindings-deb12
#   ruby-bindings   Ruby integration (yastx, y2start)       -> yast2-ruby-bindings-deb12
#   hardware-detection .probe SCR agent (Debian's libhd) -> yast2-hardware-detection-deb12
#   gems            gems missing from Debian (cfa, cheetah, abstract_method) -> ruby-*-deb12
#   yast2           yast2 library (common Ruby modules)     -> yast2-deb12
#   smoke           quick test without UI: Ruby -> YaST -> SCR -> .probe agent
#   storage-compat  minimal stand-in for yast2-storage-ng   -> yast2-storage-compat-deb12
#   libstorage      libstorage-ng (C++ library + Ruby bindings) -> libstorage-ng-deb12
#   storage-ng      yast-storage-ng (Partitioner, y2storage) -> yast2-storage-ng-deb12
#   libstorage-test unit tests of libstorage-ng (after libstorage)
#   storage-ng-test rspec tests of yast-storage-ng
#   network         yast2-network                           -> yast2-network-deb12
#   network-test    rspec tests of the Debian code (ifupdown, NetworkManager)
#   country         yast-country (time zone, language, keyboard) -> yast2-country-deb12
#   ntp-client      yast-ntp-client (systemd-timesyncd)     -> yast2-ntp-client-deb12
#   time-test       rspec tests of the Debian code of country and ntp-client
#   language-test   rspec tests of the language and keyboard modules
#   journal         yast-journal (systemd journal, faster search) -> yast2-journal-deb12
#   journal-test    rspec tests of yast-journal
#   services-manager yast-services-manager (systemd, unchanged) -> yast2-services-manager-deb12
#   services-manager-test rspec tests of yast-services-manager
#   check           checks of the .deb files (lintian, line endings) + SHA256SUMS
#
# Layout:
#   /work/src/<repo>      git sources (patched, versioned)
#   /build/<repo>         working copy + build/ directories (container disk, fast)
#   /build/stage/<pkg>    installed tree (DESTDIR) used to make the .deb
#   /work/debs/           .deb files produced
#   /work/logs/build-<step>.log
set -euo pipefail

WORK=${WORK:-/work}       # project folder (GitHub Actions: the checkout)
SRC=$WORK/src
B=/build
STAGE=$B/stage
DEBS=${DEBS:-$WORK/debs}   # output folders can be moved (second build container)
LOGS=${LOGS:-$WORK/logs}
BRANCH=SLE-15-SP6
DEBREV="~deb12+14"            # Debian version suffix of our packages
MAINT="Jarod Boulanger-Flémal <admin@oui6.be>"
JOBS=$(nproc)

export DEBIAN_FRONTEND=noninteractive
export CMAKE_INSTALL_PREFIX=/usr   # libyui reads this environment variable

mkdir -p "$B" "$STAGE" "$DEBS" "$LOGS"

log() { printf '\n>>> %s\n' "$*"; }

# --------------------------------------------------------------------------
# Common tools
# --------------------------------------------------------------------------

# Copies /work/src/<repo> to /build/<repo> (without .git; the build/ directories are kept).
sync_src() {
  rsync -a --delete --exclude .git --exclude build/ "$SRC/$1/" "$B/$1/"
}

# Version from a VERSION.cmake (MAJOR.MINOR.PATCH).
cmake_version() {
  local f=$1
  local ma mi pa
  ma=$(sed -nE 's/.*VERSION_MAJOR *"([0-9]+)".*/\1/p' "$f")
  mi=$(sed -nE 's/.*VERSION_MINOR *"([0-9]+)".*/\1/p' "$f")
  pa=$(sed -nE 's/.*VERSION_PATCH *"([0-9]+)".*/\1/p' "$f")
  echo "$ma.$mi.$pa"
}

# Out-of-source CMake build in <dir>/build, installed into $STAGE/<pkg>.
cmake_build() {
  local dir=$1 pkg=$2; shift 2
  mkdir -p "$dir/build"
  ( cd "$dir/build"
    cmake .. -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_BUILD_TYPE=RelWithDebInfo "$@"
    make -j"$JOBS"
    rm -rf "${STAGE:?}/$pkg"
    make install DESTDIR="$STAGE/$pkg" )
}

# Lists the ELF files of a tree.
elf_files() {
  find "$1" -type f ! -path '*/DEBIAN/*' -print0 |
    while IFS= read -r -d '' f; do
      file -b "$f" | grep -q '^ELF' && printf '%s\n' "$f"
    done
}

# License and origin of each package (copyright file)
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
  [yast2-country-deb12]="GPL-2.0-only|https://github.com/yast/yast-country"
  [yast2-ntp-client-deb12]="GPL-2.0-only|https://github.com/yast/yast-ntp-client"
  [yast2-journal-deb12]="GPL-2.0-only OR GPL-3.0-only|https://github.com/yast/yast-journal"
  [yast2-services-manager-deb12]="GPL-2.0-or-later|https://github.com/yast/yast-services-manager"
  [yast2-storage-compat-deb12]="GPL-2.0-only|YaST Debian 12 port (compat/y2storage)"
  [libstorage-ng-deb12]="GPL-2.0-only|https://github.com/openSUSE/libstorage-ng"
  [yast2-storage-ng-deb12]="GPL-2.0-only OR GPL-3.0-only|https://github.com/yast/yast-storage-ng"
  [ruby-cfa-deb12]="LGPL-3.0-only|https://rubygems.org/gems/cfa"
  [ruby-cheetah-deb12]="MIT|https://rubygems.org/gems/cheetah"
  [ruby-abstract-method-deb12]="MIT|https://rubygems.org/gems/abstract_method"
)

# Finishing of a package (Debian rules, checked by lintian): stripped binaries,
# permissions, compressed man pages, copyright and changelog, no git files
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
  # executable but neither ELF nor script: x bit removed
  find "$root" -type f -perm /111 ! -path '*/DEBIAN/*' -print0 |
    while IFS= read -r -d '' f; do
      [ "$(head -c2 "$f")" = "#!" ] && continue
      file -b "$f" | grep -q '^ELF' && continue
      chmod a-x "$f"
    done
  find "$root" -type f ! -path '*/DEBIAN/*' -perm 0444 -exec chmod 0644 {} +
  if [ -d "$root/usr/share/man" ]; then
    find "$root/usr/share/man" -type f ! -name '*.gz' -exec gzip -9n {} +
    # links to a compressed page: yast.8 -> yast2.8 becomes yast.8.gz -> yast2.8.gz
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
        GPL-2*GPL-3*) echo " On Debian systems, see /usr/share/common-licenses/GPL-2 and GPL-3." ;;
        GPL-2*)    echo " On Debian systems, see /usr/share/common-licenses/GPL-2." ;;
      esac
    } > "$doc/copyright"
  fi
  {
    echo "$pkg ($ver) bookworm; urgency=medium"
    echo
    echo "  * Debian 12 port of the SUSE $BRANCH branch (see PORTING.md)."
    echo
    echo " -- $MAINT  $(date -R -d "@${SOURCE_DATE_EPOCH:-$(date +%s)}")"
  } | gzip -9n > "$doc/changelog.gz"
  chmod 0644 "$doc/copyright" "$doc/changelog.gz"
}

# Menu entries of the YaST modules (/usr/share/applications/YaST2/*.desktop).
# SUSE starts them with "xdg-su -c '/sbin/yast2 <module>'": Debian 12 has no
# xdg-su, and only the ncurses interface is built. Debian way: the entry runs
# "pkexec /usr/sbin/yast2 <module>" in a terminal (Terminal=true); pkexec asks
# the desktop's polkit agent for authentication (polkit action of yast2-deb12,
# see step_yast2). KDE's own su substitution (X-KDE-SubstituteUID) is dropped:
# pkexec already runs YaST as root. The group entries (groups/, OnlyShowIn the
# YaST control center) are not menu entries and are left as they are.
fix_desktop_entries() {
  local f
  for f in "$1"/usr/share/applications/YaST2/*.desktop; do
    [ -f "$f" ] && grep -q '^X-SuSE-YaST-Call=' "$f" || continue
    sed -i -E -e 's|^Exec=xdg-su -c "(.*)"$|Exec=\1|' \
      -e 's|^Exec=(/usr)?/sbin/yast2( .*)?$|Exec=pkexec /usr/sbin/yast2\2|' \
      -e '/^(Terminal|X-KDE-SubstituteUID)=/d' -e '/^Exec=/a Terminal=true' "$f"
    grep -qx 'Exec=pkexec /usr/sbin/yast2 [^ ]*.*' "$f" ||
      { echo "$f: unexpected Exec line: $(grep '^Exec=' "$f")"; exit 1; }
  done
}

# make_deb <package> <version> <description> [<extra Depends>] [<Recommends>]
# - Depends computed by dpkg-shlibdeps + explicit dependencies
# - DEBIAN/shlibs file generated for the libraries with a SONAME
# - ldconfig trigger
# - menu entries of the YaST modules started with pkexec (fix_desktop_entries)
make_deb() {
  local pkg=$1 ver=$2 desc=$3 extra=${4:-} recommends=${5:-}
  local root=$STAGE/$pkg
  local deb=$DEBS/${pkg}_${ver}_amd64.deb
  mkdir -p "$root/DEBIAN"
  fix_desktop_entries "$root"
  tidy_package "$pkg" "$ver"

  local elfs shdeps=""
  mapfile -t elfs < <(elf_files "$root")
  if [ ${#elfs[@]} -gt 0 ]; then
    local tmp; tmp=$(mktemp -d)
    mkdir "$tmp/debian"
    printf 'Source: %s\n\nPackage: %s\nArchitecture: any\n' "$pkg" "$pkg" > "$tmp/debian/control"
    # private libraries of the package itself
    local libdirs=()
    while IFS= read -r d; do libdirs+=("-l$d"); done < <(printf '%s\n' "${elfs[@]}" | xargs -n1 dirname | sort -u)
    shdeps=$(cd "$tmp" && dpkg-shlibdeps -O --ignore-missing-info "${libdirs[@]}" -e"${elfs[@]}" |
             sed -n 's/^shlibs:Depends=//p')
    rm -rf "$tmp"

    # shlibs: "<name> <soversion> <package> (>= <version>)"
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

  # explicit dependencies first: they win over those of dpkg-shlibdeps for the same package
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
    [ -n "$recommends" ] && echo "Recommends: $recommends"
    echo "Section: admin"
    echo "Priority: optional"
    echo "Description: $desc"
    echo " Debian 12 port of the SUSE $BRANCH branch (see PORTING.md)."
  } > "$root/DEBIAN/control"

  dpkg-deb --root-owner-group --build "$root" "$deb" >/dev/null
  log "package: $deb"
  dpkg-deb -f "$deb" Package Version Depends
}

# Version from package/*.spec (YaST repositories).
spec_version() {
  sed -nE 's/^Version:[[:space:]]+([^[:space:]]+).*/\1/p' "$1"/package/*.spec | head -1
}

# YaST autotools build in /build/<repo> (in place: y2automake does not handle VPATH),
# installed into $STAGE/<pkg>. Generated files are kept between two runs.
autotools_build() {
  local dir=$1 pkg=$2; shift 2
  ( cd "$dir"
    if [ ! -x configure ]; then
      if [ -x build-tools/scripts/y2autoconf ]; then
        make -f Makefile.cvs all          # yast-devtools bootstraps with its own scripts
      else
        y2tool y2autoconf
        y2tool y2automake
        autoreconf --force --install
      fi
      # outputs newer than their inputs: otherwise make runs the autotools
      # again, and the ACLOCAL_AMFLAGS of yast-devtools ("$(if test -d ...)")
      # stops make ("insufficient number of arguments to function 'if'")
      touch aclocal.m4
      touch configure
      find . -name Makefile.in -exec touch {} +
      [ ! -f config.h.in ] || touch config.h.in
    fi
    [ -f Makefile ] || ./configure --prefix=/usr --libdir=/usr/lib \
        --sysconfdir=/etc --localstatedir=/var \
        --disable-debug --disable-silent-rules "$@"
    make -j"$JOBS"
    rm -rf "${STAGE:?}/$pkg"
    make install DESTDIR="$STAGE/$pkg" )
}

# Copy without --delete (keeps configure, Makefile, generated *.o in place).
sync_src_keep() {
  rsync -a --exclude .git "$SRC/$1/" "$B/$1/"
}

install_deb() {
  apt-get install -y --reinstall --allow-downgrades "$1"
}

# --------------------------------------------------------------------------
# Steps
# --------------------------------------------------------------------------

step_deps() {
  log "apt: build dependencies"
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

  log "locales C.UTF-8 / fr_FR.UTF-8 (ncurses needs UTF-8)"
  sed -i 's/^# *\(fr_FR.UTF-8\)/\1/' /etc/locale.gen
  locale-gen

  log "gems missing from Debian 12"
  # exact versions: the same packages are built everywhere (local container, GitHub Actions)
  gem install --no-document cfa:1.0.2 cheetah:1.0.0 abstract_method:1.2.1     yast-rake:0.2.52 packaging_rake_tasks:1.5.4
  gem list --local | grep -E '^(cfa|cheetah|abstract_method|yast-rake|packaging_rake_tasks|ruby-augeas|fast_gettext) ' \
    | tee "$LOGS/gems-versions.txt"

  log "extra repositories"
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
  # WERROR=OFF: GCC 12 emits warnings unknown to GCC 7 (SLE 15) -> do not break the build
  cmake_build "$B/libyui/libyui" libyui-deb12 \
    -DWERROR=OFF -DBUILD_EXAMPLES=OFF -DBUILD_DOC=OFF
  make_deb libyui-deb12 "$ver" "libyui - YaST user interface library (core, headers included)"
  install_deb "$DEBS/libyui-deb12_${ver}_amd64.deb"
}

step_libyui-ncurses() {
  sync_src libyui
  local ver; ver=$(cmake_version "$B/libyui/VERSION.cmake")$DEBREV
  # libyui-ncurses compiles against ../../libyui/build/src: libyui must be built in /build
  [ -d "$B/libyui/libyui/build/src" ] || { echo "Run the libyui step first"; exit 1; }
  cmake_build "$B/libyui/libyui-ncurses" libyui-ncurses-deb12 \
    -DWERROR=OFF -DBUILD_DOC=OFF
  make_deb libyui-ncurses-deb12 "$ver" "libyui - ncurses backend (text mode)" \
    "libyui-deb12 (= $ver)"
  install_deb "$DEBS/libyui-ncurses-deb12_${ver}_amd64.deb"
}

step_devtools() {
  sync_src_keep yast-devtools
  local ver; ver=$(spec_version "$B/yast-devtools")$DEBREV
  autotools_build "$B/yast-devtools" yast2-devtools-deb12
  make_deb yast2-devtools-deb12 "$ver" "YaST - development tools (y2tool, autotools/CMake macros)" \
    "autoconf, automake, libtool, pkg-config, gettext, perl, libxml-writer-perl, ruby"
  install_deb "$DEBS/yast2-devtools-deb12_${ver}_amd64.deb"
}

step_core() {
  sync_src_keep yast-core
  local ver; ver=$(spec_version "$B/yast-core")$DEBREV
  command -v y2tool >/dev/null || { echo "Run the devtools step first"; exit 1; }
  autotools_build "$B/yast-core" yast2-core-deb12
  make_deb yast2-core-deb12 "$ver" "YaST - core (YCP interpreter, WFM, SCR agents, headers included)" \
    "perl, ruby"
  install_deb "$DEBS/yast2-core-deb12_${ver}_amd64.deb"
}

step_ycp-ui-bindings() {
  sync_src_keep yast-ycp-ui-bindings
  local ver; ver=$(spec_version "$B/yast-ycp-ui-bindings")$DEBREV
  autotools_build "$B/yast-ycp-ui-bindings" yast2-ycp-ui-bindings-deb12
  make_deb yast2-ycp-ui-bindings-deb12 "$ver" "YaST - bridge between the YaST interpreter and libyui (headers included)" \
    "yast2-core-deb12, libyui-deb12"
  install_deb "$DEBS/yast2-ycp-ui-bindings-deb12_${ver}_amd64.deb"
}

step_ruby-bindings() {
  sync_src yast-ruby-bindings
  local ver; ver=$(spec_version "$B/yast-ruby-bindings")$DEBREV
  # -DLIB=lib: like the SUSE .spec (-DLIB=%{_lib}); YastCommon.cmake would choose lib64 otherwise.
  # CMAKE_MODULE_PATH: FindYast.cmake is installed by devtools in /usr/share/cmake/Modules,
  # which is SUSE's CMAKE_ROOT but not Debian's (/usr/share/cmake-3.25).
  cmake_build "$B/yast-ruby-bindings" yast2-ruby-bindings-deb12 \
    -DLIB=lib -DCMAKE_SKIP_RPATH=1 \
    -DCMAKE_MODULE_PATH="$B/yast-ruby-bindings/cmake/modules;/usr/share/cmake/Modules"
  make_deb yast2-ruby-bindings-deb12 "$ver" "YaST - Ruby integration (Yast:: modules, y2start)" \
    "ruby, ruby3.1, ruby-fast-gettext, yast2-core-deb12, yast2-ycp-ui-bindings-deb12"
  install_deb "$DEBS/yast2-ruby-bindings-deb12_${ver}_amd64.deb"
}

step_hardware-detection() {
  sync_src_keep yast-hardware-detection
  local ver; ver=$(spec_version "$B/yast-hardware-detection")$DEBREV
  autotools_build "$B/yast-hardware-detection" yast2-hardware-detection-deb12
  make_deb yast2-hardware-detection-deb12 "$ver" "YaST - .probe SCR agent (hardware detection with libhd/hwinfo)" \
    "yast2-core-deb12, hwinfo"
  install_deb "$DEBS/yast2-hardware-detection-deb12_${ver}_amd64.deb"
}

step_yast2() {
  sync_src yast-yast2
  local ver; ver=$(spec_version "$B/yast-yast2")$DEBREV
  rm -rf "${STAGE:?}/yast2-deb12"
  # directories created by the %install of the SUSE .spec
  local d
  for d in usr/share/YaST2/{clients,desktop,images,locale,modules,scrconf,data,include,lib,schema/control/rnc,schema/autoyast/rnc} \
           usr/lib/YaST2/bin var/lib/YaST2/hooks var/log/YaST2 etc/YaST2; do
    mkdir -p "$STAGE/yast2-deb12/$d"
  done
  ( cd "$B/yast-yast2" && rake install DESTDIR="$STAGE/yast2-deb12" )
  # No /sbin/yast* links: Debian 12 has a merged /usr (/sbin -> /usr/sbin).
  # Purge: YaST logs and run-time data removed (Debian policy 10.8)
  mkdir -p "$STAGE/yast2-deb12/DEBIAN"
  cat > "$STAGE/yast2-deb12/DEBIAN/postrm" <<'EOS'
#!/bin/sh
set -e
if [ "$1" = purge ]; then
  rm -rf /var/log/YaST2 /var/lib/YaST2
fi
EOS
  chmod 0755 "$STAGE/yast2-deb12/DEBIAN/postrm"
  # No /var/log/messages on Debian (no syslog daemon by default): the system log
  # is read with the journal module (yast2-journal-deb12); the file viewer entry
  # becomes "Log Files" (dpkg, apt, YaST logs), without the SUSE file argument
  sed -i -e 's|^Exec=.*|Exec=/usr/sbin/yast2 view_anymsg|' \
    -e 's|^X-SuSE-YaST-Argument=.*|X-SuSE-YaST-Argument=|' \
    -e 's|^Name=.*|Name=Log Files|' \
    -e 's|^GenericName=.*|GenericName=Display log files (dpkg, apt, YaST)|' \
    -e 's|^X-SuSE-YaST-Keywords=.*|X-SuSE-YaST-Keywords=log,files,dpkg,apt,y2log|' \
    "$STAGE/yast2-deb12/usr/share/applications/YaST2/messages.desktop"
  # Menu entries: "pkexec /usr/sbin/yast2 <module>" (see fix_desktop_entries).
  # Administrator authentication each time (Debian: root, or a member of the
  # sudo group); pkexec is recommended, not required (yast as root needs none)
  install -d "$STAGE/yast2-deb12/usr/share/polkit-1/actions"
  cat > "$STAGE/yast2-deb12/usr/share/polkit-1/actions/org.opensuse.yast.pkexec.yast2.policy" <<'EOS'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE policyconfig PUBLIC
 "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
<policyconfig>
  <vendor>YaST for Debian 12</vendor>
  <action id="org.opensuse.yast.pkexec.yast2">
    <description>Run YaST</description>
    <message>Authentication is required to run the YaST system administration tool</message>
    <icon_name>yast</icon_name>
    <defaults>
      <allow_any>auth_admin</allow_any>
      <allow_inactive>auth_admin</allow_inactive>
      <allow_active>auth_admin</allow_active>
    </defaults>
    <annotate key="org.freedesktop.policykit.exec.path">/usr/sbin/yast2</annotate>
  </action>
</policyconfig>
EOS
  chmod 0644 "$STAGE/yast2-deb12/usr/share/polkit-1/actions/org.opensuse.yast.pkexec.yast2.policy"
  make_deb yast2-deb12 "$ver" "YaST - yast2 library (common modules, yast/yast2 scripts)" \
    "yast2-ruby-bindings-deb12, yast2-ycp-ui-bindings-deb12, yast2-hardware-detection-deb12, libyui-ncurses-deb12, ruby-abstract-method-deb12, ruby-cheetah-deb12, ruby-cfa-deb12, augeas-lenses, ruby-augeas, ruby-nokogiri, ruby-simpleidn, gpg" \
    "pkexec"
  install_deb "$DEBS/yast2-deb12_${ver}_amd64.deb"
}

# Ruby gems missing from Debian 12 (installed by "gem install" in the deps step):
# packaged as .deb so that "apt install" is enough on a fresh machine.
# gem_deb <gem> <package> <description> [<Depends>]
gem_deb() {
  local gem=$1 pkg=$2 desc=$3 deps=${4:-ruby}
  local dir ver vendor
  dir=$(ruby -e "print Gem::Specification.find_by_name('$gem').full_gem_path")
  ver=$(ruby -e "print Gem::Specification.find_by_name('$gem').version")$DEBREV
  vendor=$(ruby -rrbconfig -e 'print RbConfig::CONFIG["vendorlibdir"]')
  rm -rf "${STAGE:?}/$pkg"
  mkdir -p "$STAGE/$pkg$vendor" "$STAGE/$pkg/usr/share/doc/$pkg"
  cp -r "$dir/lib/." "$STAGE/$pkg$vendor/"
  # VERSION = File.read(".../VERSION"): the VERSION file is at the root of the gem,
  # outside lib/ -> version hardcoded (like gem2deb)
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
  gem_deb abstract_method ruby-abstract-method-deb12 "Ruby - abstract_method gem (abstract methods, used by YaST)"
  gem_deb cheetah ruby-cheetah-deb12 "Ruby - cheetah gem (command execution, used by YaST)" \
    "ruby, ruby-abstract-method-deb12"
  gem_deb cfa ruby-cfa-deb12 "Ruby - cfa gem (configuration file models through Augeas, used by YaST)" \
    "ruby, ruby-augeas"
}

step_storage-compat() {
  local pkg=yast2-storage-compat-deb12 ver="0.1$DEBREV"
  local vendor; vendor=$(ruby -rrbconfig -e 'print RbConfig::CONFIG["vendorlibdir"]')
  rm -rf "${STAGE:?}/$pkg"
  install -D -m 644 "$WORK/compat/y2storage/lib/y2storage.rb" "$STAGE/$pkg$vendor/y2storage.rb"
  make_deb "$pkg" "$ver" "YaST - minimal stand-in for yast2-storage-ng (network root or not)" \
    "ruby"
  install_deb "$DEBS/${pkg}_${ver}_amd64.deb"
}

# --------------------------------------------------------------------------
# Storage: libstorage-ng + yast-storage-ng (the Partitioner)
# --------------------------------------------------------------------------

# Build dependencies of libstorage-ng and of the yast-storage-ng tests (kept
# here, apart from step_deps, so the storage steps stand on their own)
storage_build_deps() {
  apt-get install -y --no-install-recommends \
    swig libxml2-dev libjson-c-dev python3-dev graphviz \
    ruby-test-unit ruby-dbus parted lsscsi locales
  # the yast-storage-ng tests run with LC_ALL=en_US.UTF-8
  if ! locale -a | grep -qi '^en_US.utf8$'; then
    sed -i 's/^# *\(en_US.UTF-8\)/\1/' /etc/locale.gen
    locale-gen
  fi
}

# libstorage-ng: autotools. The version is the last upstream tag of the
# debian12 branch, written to VERSION (upstream's git2log does the same).
step_libstorage() {
  storage_build_deps
  sync_src_keep libstorage-ng
  local dir=$B/libstorage-ng pkg=libstorage-ng-deb12
  git config --global --add safe.directory "$SRC/libstorage-ng"
  git -C "$SRC/libstorage-ng" describe --tags --abbrev=0 > "$dir/VERSION"
  local ver; ver=$(cat "$dir/VERSION")$DEBREV
  ( cd "$dir"
    if [ ! -x configure ]; then
      libtoolize
      aclocal
      autoconf
      autoheader
      automake --add-missing --foreign
    fi
    # Debian keeps ruby/config.h in the multiarch folder (rubyarchhdrdir)
    [ -f Makefile ] || ./configure --prefix=/usr --libdir=/usr/lib --sysconfdir=/etc \
      CPPFLAGS="-I$(ruby -rrbconfig -e 'print RbConfig::CONFIG["rubyarchhdrdir"]')"
    make -j"$JOBS"
    rm -rf "${STAGE:?}/$pkg"
    make install DESTDIR="$STAGE/$pkg" )
  # Ruby bindings only: no Python module or tests, no libtool archives, no
  # API docs; English only, like the rest of the port (no translations)
  find "$STAGE/$pkg" -name '*.la' -delete
  rm -rf "$STAGE/$pkg"/usr/lib/python3* "$STAGE/$pkg"/usr/lib/libstorage-ng/integration-tests \
    "$STAGE/$pkg"/usr/share/doc/libstorage-ng/autodocs "$STAGE/$pkg"/usr/share/locale
  make_deb "$pkg" "$ver" "libstorage-ng - storage library with Ruby bindings" \
    "ruby, parted, fdisk, lsscsi, udev, dmsetup, e2fsprogs"
  install_deb "$DEBS/${pkg}_${ver}_amd64.deb"
}

# yast-storage-ng: the Partitioner (yast2 storage / yast2 disk) and the
# Y2Storage library. It replaces the stand-in yast2-storage-compat-deb12.
step_storage-ng() {
  sync_src yast-storage-ng
  local pkg=yast2-storage-ng-deb12
  local ver; ver=$(spec_version "$B/yast-storage-ng")$DEBREV
  rm -rf "${STAGE:?}/$pkg"
  ( cd "$B/yast-storage-ng" && rake install DESTDIR="$STAGE/$pkg" )
  # no sysconfig on Debian: without /etc/sysconfig/storage the defaults apply (mount by UUID)
  rm -rf "$STAGE/$pkg/usr/share/fillup-templates"
  make_deb "$pkg" "$ver" "YaST - storage: the Partitioner and the Y2Storage library" \
    "yast2-deb12, libstorage-ng-deb12, ruby-dbus"
  # the real library replaces the stand-in (same Ruby file y2storage.rb)
  local ctl; ctl=$(mktemp -d)
  dpkg-deb -R "$DEBS/${pkg}_${ver}_amd64.deb" "$ctl"
  sed -i '/^Depends:/a Provides: yast2-storage-compat-deb12\nReplaces: yast2-storage-compat-deb12\nConflicts: yast2-storage-compat-deb12' "$ctl/DEBIAN/control"
  dpkg-deb --root-owner-group --build "$ctl" "$DEBS/${pkg}_${ver}_amd64.deb" >/dev/null
  rm -rf "$ctl"
  dpkg-deb -f "$DEBS/${pkg}_${ver}_amd64.deb" Provides Replaces Conflicts
  install_deb "$DEBS/${pkg}_${ver}_amd64.deb"
}

# Unit tests of libstorage-ng (boost), in the build folder of step libstorage.
# The locale tests need de_CH, de_DE, en_GB and fr_FR. Expected failures:
# systemcmd (Debian's /bin/sh, dash, reports a crashed command as 139, bash as
# -127) and humanstring (French units "Mio" come from the translations, which
# this port does not ship: English only).
step_libstorage-test() {
  apt-get install -y --no-install-recommends libboost-test-dev
  local l
  for l in de_CH de_DE en_GB fr_FR en_US; do
    sed -i "s/^# *\($l.UTF-8\)/\1/" /etc/locale.gen
  done
  locale-gen
  local dir=$B/libstorage-ng
  [ -f "$dir/Makefile" ] || { echo "run step libstorage first"; exit 1; }
  # sources copied from a Windows folder are all executable: the test of a
  # non-executable command uses segfaulter.cc
  chmod -x "$dir"/testsuite/helpers/*.cc
  ( cd "$dir" && make -k -j"$JOBS" check XFAIL_TESTS="systemcmd.test humanstring.test" > "$LOGS/libstorage-test.log" 2>&1 ) || {
    grep -h '^FAIL\|^ERROR' $(find "$dir/testsuite" -name test-suite.log); exit 1; }
  find "$dir/testsuite" -name test-suite.log -exec grep -h '^# \(TOTAL\|PASS\|FAIL\|XFAIL\|ERROR\)' {} + |
    awk '{n[$2]+=$3} END {printf "libstorage-ng tests: %d total, %d pass, %d xfail, %d fail, %d error\n", n["TOTAL:"], n["PASS:"], n["XFAIL:"], n["FAIL:"], n["ERROR:"]}'
}

step_storage-ng-test() {
  sync_src yast-storage-ng
  ( cd "$B/yast-storage-ng" && TERM=${TERM:-xterm} rspec --pattern "test/**/*_test.rb" > "$LOGS/storage-ng-test-rspec.log" 2>&1 ) ||
    { tail -60 "$LOGS/storage-ng-test-rspec.log" | tr -cd '[:print:]\n'; exit 1; }
  grep -a -E '^[0-9]+ examples' "$LOGS/storage-ng-test-rspec.log"
}

step_network() {
  sync_src yast-network
  local ver; ver=$(spec_version "$B/yast-network")$DEBREV
  rm -rf "${STAGE:?}/yast2-network-deb12"
  ( cd "$B/yast-network" && rake install DESTDIR="$STAGE/yast2-network-deb12" )
  make_deb yast2-network-deb12 "$ver" "YaST - network configuration" \
    "yast2-deb12, yast2-storage-compat-deb12, augeas-lenses, hwinfo, iproute2, ifupdown, ethtool"
  install_deb "$DEBS/yast2-network-deb12_${ver}_amd64.deb"
}

# Date and time: only the time zone part of yast-country is packaged. Keyboard
# and language are not ported: their screens, clients and modules are left out,
# except the Language module (the time zone module uses it).
step_country() {
  sync_src yast-country
  local ver; ver=$(spec_version "$B/yast-country")$DEBREV
  local root=$STAGE/yast2-country-deb12 y=$STAGE/yast2-country-deb12/usr/share/YaST2
  rm -rf "${root:?}"
  ( cd "$B/yast-country" && rake install DESTDIR="$root" )
  # YaPI: Perl interface for the old YaST web service (no Perl bindings here)
  rm -rf "$y"/modules/YaPI
  # Debian port: language = locales (locales: /etc/locale.gen, locale-gen,
  # /etc/default/locale), keyboard = /etc/default/keyboard
  # (keyboard-configuration, applied to the console by console-setup)
  make_deb yast2-country-deb12 "$ver" "YaST - date and time, language, keyboard" \
    "yast2-deb12, tzdata, systemd, locales, keyboard-configuration, console-setup, xkb-data"
  install_deb "$DEBS/yast2-country-deb12_${ver}_amd64.deb"
}

# NTP configuration with systemd-timesyncd, Debian's default time service (YaST
# installs it if missing); the chrony timer of SUSE is left out
step_ntp-client() {
  sync_src yast-ntp-client
  local ver; ver=$(spec_version "$B/yast-ntp-client")$DEBREV
  local root=$STAGE/yast2-ntp-client-deb12
  rm -rf "${root:?}"
  ( cd "$B/yast-ntp-client" && rake install DESTDIR="$root" )
  rm -rf "$root/usr/lib/systemd"
  rm -f "$root/usr/share/YaST2/data/yast-timesync.timer.erb"
  make_deb yast2-ntp-client-deb12 "$ver" "YaST - NTP configuration (systemd-timesyncd)"     "yast2-deb12, yast2-network-deb12, yast2-country-deb12, augeas-lenses"
  install_deb "$DEBS/yast2-ntp-client-deb12_${ver}_amd64.deb"
}

# System log: yast-journal reads the systemd journal with journalctl, which is
# also Debian's default (persistent journal in /var/log/journal): used unchanged
step_journal() {
  sync_src yast-journal
  local ver; ver=$(spec_version "$B/yast-journal")$DEBREV
  local root=$STAGE/yast2-journal-deb12
  rm -rf "${root:?}"
  ( cd "$B/yast-journal" && rake install DESTDIR="$root" )
  make_deb yast2-journal-deb12 "$ver" "YaST - systemd journal viewer (system log)" "yast2-deb12, systemd"
  install_deb "$DEBS/yast2-journal-deb12_${ver}_amd64.deb"
}

step_journal-test() {
  sync_src yast-journal
  # the dialog tests open the ncurses interface: terminal type needed, output dropped
  ( cd "$B/yast-journal" && TERM=${TERM:-xterm} rspec test/*_test.rb > "$LOGS/journal-test-rspec.log" 2>&1 ) ||
    { tail -40 "$LOGS/journal-test-rspec.log" | tr -cd '[:print:]\n'; exit 1; }
  grep -a -E '^[0-9]+ examples' "$LOGS/journal-test-rspec.log"
}

# Services manager: yast-services-manager drives systemd (systemctl and the
# Yast2::Systemd classes of yast2), which Debian uses too: used unchanged.
# Depends on the journal module for its "Show Log" button.
step_services-manager() {
  sync_src yast-services-manager
  local ver; ver=$(spec_version "$B/yast-services-manager")$DEBREV
  local root=$STAGE/yast2-services-manager-deb12
  rm -rf "${root:?}"
  ( cd "$B/yast-services-manager" && rake install DESTDIR="$root" )
  make_deb yast2-services-manager-deb12 "$ver" "YaST - systemd services manager" "yast2-deb12, yast2-journal-deb12, systemd"
  install_deb "$DEBS/yast2-services-manager-deb12_${ver}_amd64.deb"
}

step_services-manager-test() {
  sync_src yast-services-manager
  ( cd "$B/yast-services-manager" && TERM=${TERM:-xterm} rspec test/*_test.rb test/*/*_test.rb > "$LOGS/services-manager-test-rspec.log" 2>&1 ) ||
    { tail -40 "$LOGS/services-manager-test-rspec.log" | tr -cd '[:print:]\n'; exit 1; }
  grep -a -E '^[0-9]+ examples' "$LOGS/services-manager-test-rspec.log"
}

# rspec tests of the Debian code of the date and time modules, and the SUSE
# tests (SUSE mode, see test_helper.rb of yast-ntp-client)
step_time-test() {
  sync_src yast-country
  sync_src yast-ntp-client
  # ntp_client_test.rb is left out: 3 of its SUSE examples parse a chrony fixture
  # that the chrony lens of Debian's augeas-lenses 1.14 rejects (chrony is not
  # used on Debian)
  ( cd "$B/yast-ntp-client" && rspec --format documentation test/debian/*_test.rb       test/ntp_client_proposal_test.rb $(find test/cfa test/y2ntp_client -name '*_test.rb') )
  ( cd "$B/yast-country" && rspec --format documentation timezone/test/*_test.rb )
}

# rspec tests of the language and keyboard modules (Debian code tagged
# "debian: true"). Left out: one SUSE example comparing the YaST keyboards with
# /usr/share/systemd/kbd-model-map, older on Debian and not used there.
step_language-test() {
  sync_src yast-country
  # two runs: rspec applies line filters to every file of a run
  ( cd "$B/yast-country" && export TERM=${TERM:-xterm} &&
    rspec $(find keyboard/test language/test console/test \( -name '*_test.rb' -o -name '*_spec.rb' \) \
      ! -name keyboards_spec.rb | sort) > "$LOGS/language-test-rspec.log" 2>&1 &&
    rspec keyboard/test/keyboards_spec.rb:11:32:46:60:74 >> "$LOGS/language-test-rspec.log" 2>&1 ) ||
    { tail -40 "$LOGS/language-test-rspec.log" | tr -cd '[:print:]\n'; exit 1; }
  grep -a -E '^[0-9]+ examples' "$LOGS/language-test-rspec.log"
}

# rspec tests of the Debian code: ifupdown and NetworkManager backends, and the
# SUSE tests adapted to Debian (in the build tree, without installing)
step_network-test() {
  sync_src yast-network
  # test_helper.rb forces LANG=en_US.UTF-8
  if ! locale -a 2>/dev/null | grep -qi '^en_US.utf8$'; then
    sed -i 's/^# *\(en_US.UTF-8\)/\1/' /etc/locale.gen
    locale-gen
  fi
  # YaST tests are named *_test.rb (rspec only looks for *_spec.rb by default)
  ( cd "$B/yast-network" && rspec --format documentation test/y2network/ifupdown/*_test.rb test/y2network/backends/ifupdown_test.rb \
      test/y2network/network_manager/*_test.rb test/y2network/network_manager/connection_config_writers/*_test.rb \
      test/y2network/none/config_writer_test.rb test/y2network/backend_test.rb test/dns_test.rb test/y2network/clients/dns_test.rb test/lan_address_include_test.rb       test/y2network/ntp_server_test.rb test/lan_test.rb )
}

# Checks of the produced .deb files, then SHA256SUMS. Fails on any lintian error
# or warning not accepted below, and on text files with CRLF line endings
# (sources checked out with Git for Windows conversion).
#
# Accepted lintian tags (see PORTING.md, "Package quality"):
# - copyright-without-copyright-notice: upstream holders named without notice line
# - non-empty-dependency_libs-in-la-file: YaST loads its plugins through the .la files
# - custom-library-search-path: RUNPATH /usr/lib/YaST2/plugin of the YaST plugins
# - package-name-doesnt-match-sonames, link-to-shared-library-in-wrong-package,
#   pkg-config-unavailable-for-cross-compilation: one package per component,
#   libraries and headers together (no lib*/-dev split)
# - package-has-unnecessary-activation-of-ldconfig-trigger: added to every package
#   with ELF files, harmless
# - no-manual-page: none upstream (ycpc, y2tool, save_y2logs, libyui-terminal)
# - absolute-symlink-in-top-level-folder: link of yast2-devtools to its data folder
LINTIAN_ACCEPTED=copyright-without-copyright-notice,non-empty-dependency_libs-in-la-file,custom-library-search-path,package-name-doesnt-match-sonames,link-to-shared-library-in-wrong-package,pkg-config-unavailable-for-cross-compilation,package-has-unnecessary-activation-of-ldconfig-trigger,no-manual-page,absolute-symlink-in-top-level-folder

step_check() {
  command -v lintian >/dev/null || apt-get install -y --no-install-recommends lintian
  local debs=("$DEBS"/*.deb) tmp bad
  [ -e "${debs[0]}" ] || { echo "No .deb in $DEBS"; exit 1; }
  log "lintian"
  lintian --fail-on error,warning --suppress-tags "$LINTIAN_ACCEPTED" "${debs[@]}"
  log "line endings"
  tmp=$(mktemp -d)
  for f in "${debs[@]}"; do dpkg-deb -x "$f" "$tmp"; done
  # (the pattern stays text: a raw CR here was once turned into a line
  # break, and grep then failed quietly)
  bad=$(grep -rlIP '\r$' "$tmp" || true)
  rm -rf "$tmp"
  [ -z "$bad" ] || { echo "CRLF line endings in:"; echo "$bad"; exit 1; }
  log "versions"
  for f in "${debs[@]}"; do
    dpkg-deb -f "$f" Version | grep -q -- "$DEBREV\$" || { echo "$f: version without $DEBREV"; exit 1; }
  done
  ( cd "$DEBS" && sha256sum -- *.deb > SHA256SUMS && cat SHA256SUMS )
  log "build environment (logs/build-env.txt)"
  { echo "# Debian $(cat /etc/debian_version), packages of the build container"
    dpkg-query -W -f '${Package} ${Version} ${Architecture}
' | grep -v -- '-deb12 '
    echo "# gems"
    gem list --local | grep -E '^(cfa|cheetah|abstract_method|yast-rake|packaging_rake_tasks) '
  } > "$LOGS/build-env.txt"
  wc -l < "$LOGS/build-env.txt"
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
    puts "SCR .probe.netcard      : #{cards.size} card(s)"
    cards.each { |c| puts "   - #{c["dev_name"]} #{c["model"]}" }
  '
}

# --------------------------------------------------------------------------

[ $# -gt 0 ] || { sed -n '2,35p' "$0"; exit 1; }
for s in "$@"; do
  declare -F "step_$s" >/dev/null || { echo "Unknown step: $s"; exit 1; }
done
for s in "$@"; do
  log "=============== step $s ==============="
  set +e
  ( set -e; "step_$s" ) 2>&1 | tee "$LOGS/build-$s.log"
  rc=${PIPESTATUS[0]}
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "!!! step $s failed (code $rc) — see $LOGS/build-$s.log"
    exit "$rc"
  fi
  echo "=== step $s: OK ==="
done
