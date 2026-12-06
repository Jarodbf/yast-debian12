#!/bin/bash
# Package lifecycle on the VM: upgrade, removal, purge, new installation.
# After each phase: the network configuration is intact and the network works (YaST
# is only a configuration tool: removing it must not change anything in the network).
#
#   DEBS=/root/yast-debs-new bash 18-package-lifecycle.sh <phase>
#
# Phases: snapshot upgrade remove purge install
export LANG=C.UTF-8 TERM=dumb DEBIAN_FRONTEND=noninteractive
DEBS=${DEBS:-/root/yast-debs-new}
STATE=/root/lifecycle
FAILED=0
mkdir -p "$STATE"

check() {
  local label=$1; shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $label"; else echo "FAIL  $label"; FAILED=1; fi
}

our_packages() {
  dpkg-query -W -f '${Package} ${db:Status-Abbrev}\n' '*-deb12' 2>/dev/null |
    awk '$2 ~ /^[ir]/ {print $1}' | grep -v '^yast2-devtools-deb12$'
}

network_state() {
  {
    find /etc/network /etc/NetworkManager /etc/dhcp /etc/hosts /etc/hostname /etc/sysctl.d \
      -type f -print0 2>/dev/null | sort -z | xargs -0 sha256sum
    systemctl is-enabled networking NetworkManager 2>&1
    ip -br -4 addr | grep -v '^lo' | awk '{print $1, $3}' | sort
  }
}

network_ok() {
  ping -c1 -W2 10.0.2.2 && getent ahosts deb.debian.org
}

check_network() {
  network_state > "$STATE/net-now.txt"
  check "network configuration unchanged" diff -q "$STATE/net-before.txt" "$STATE/net-now.txt"
  check "network works (gateway, DNS)" network_ok
}

yast_works() {
  timeout 120 yast lan list 2>&1 | grep -q enp0s8
}

case "$1" in
  snapshot)
    network_state > "$STATE/net-before.txt"
    our_packages | xargs -r dpkg-query -W -f '${Package} ${Version}\n' | tee "$STATE/versions-before.txt"
    ;;
  upgrade)
    # the gems installed by "gem install" (old method) make way for the packages
    gem uninstall -a -x -I abstract_method cheetah cfa >/dev/null 2>&1
    apt-get install -y -q "$DEBS"/*.deb > "$STATE/upgrade.log" 2>&1
    check "apt install of the new packages" grep -q "^Setting up yast2-network-deb12" "$STATE/upgrade.log"
    check "no apt error" bash -c "! grep -qE '^(E:|dpkg: error)' $STATE/upgrade.log"
    # revision of the new packages, taken from their file names (e.g. ~deb12+3)
    rev=$(ls "$DEBS"/yast2-network-deb12_*.deb | sed -E 's/.*(~deb12\+[0-9]+)_.*/\1/')
    check "all versions are $rev" bash -c \
      "dpkg-query -W -f '\${Version}\n' \$(dpkg-query -W -f '\${Package}\n' '*-deb12' | grep -v devtools) | grep -vF '$rev' | grep -q . && exit 1 || exit 0"
    check "gems provided by the packages" bash -c "! gem list -i cheetah && ruby -e 'require \"cheetah\"; require \"cfa/base_model\"'"
    check "yast lan list works" yast_works
    check_network
    ;;
  remove)
    our_packages > "$STATE/packages.txt"
    xargs -a "$STATE/packages.txt" dpkg -L | sort -u > "$STATE/files.txt"
    xargs -a "$STATE/packages.txt" apt-get remove -y -q > "$STATE/remove.log" 2>&1
    check "apt remove" bash -c "! grep -qE '^(E:|dpkg: error)' $STATE/remove.log"
    left=$(while read -r f; do [ -f "$f" ] && ! grep -qx "$f" <(cat /var/lib/dpkg/info/*.conffiles 2>/dev/null) && echo "$f"; done < "$STATE/files.txt")
    [ -n "$left" ] && printf '      left: %s\n' $left | head -20
    check "no file of the packages left (except configuration files)" test -z "$left"
    check "yast command removed" bash -c "! command -v yast"
    check_network
    ;;
  purge)
    xargs -a "$STATE/packages.txt" dpkg --purge > "$STATE/purge.log" 2>&1
    check "dpkg --purge" bash -c "! grep -qE 'dpkg: error' $STATE/purge.log"
    check "no package left in rc state" bash -c "! dpkg -l '*-deb12' 2>/dev/null | grep -q '^rc'"
    for d in /etc/YaST2 /usr/share/YaST2 /usr/lib/YaST2 /var/lib/YaST2; do
      if [ -e "$d" ]; then
        echo "      left: $d ($(find "$d" | wc -l) entries)"
        find "$d" -type f | head -5 | sed 's/^/        /'
      fi
    done
    check "no YaST directory left in /etc, /usr, /var/lib" bash -c \
      "! ls -d /etc/YaST2 /usr/share/YaST2 /usr/lib/YaST2 /var/lib/YaST2 2>/dev/null | grep -q ."
    check "logs /var/log/YaST2 removed" test ! -e /var/log/YaST2
    check_network
    ;;
  install)
    apt-get install -y -q "$DEBS"/*.deb > "$STATE/install.log" 2>&1
    check "apt install on a system without YaST" grep -q "^Setting up yast2-network-deb12" "$STATE/install.log"
    check "no apt error" bash -c "! grep -qE '^(E:|dpkg: error)' $STATE/install.log"
    check "yast lan list works" yast_works
    check "apt check (consistent dependencies)" apt-get check
    check_network
    ;;
  *)
    echo "usage: $0 snapshot|upgrade|remove|purge|install"; exit 2 ;;
esac
exit $FAILED
