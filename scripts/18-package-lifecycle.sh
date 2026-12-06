#!/bin/bash
# Cycle de vie des paquets sur la VM : mise à jour, suppression, purge, réinstallation.
# Après chaque phase : la configuration réseau est intacte et le réseau marche (YaST
# n'est qu'un outil de configuration : le retirer ne doit rien changer au réseau).
#
#   DEBS=/root/yast-debs-new bash 18-package-lifecycle.sh <phase>
#
# Phases : snapshot upgrade remove purge install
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
  check "configuration réseau inchangée" diff -q "$STATE/net-before.txt" "$STATE/net-now.txt"
  check "le réseau marche (passerelle, DNS)" network_ok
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
    # les gems installées par "gem install" (ancienne méthode) laissent la place aux paquets
    gem uninstall -a -x -I abstract_method cheetah cfa >/dev/null 2>&1
    apt-get install -y -q "$DEBS"/*.deb > "$STATE/upgrade.log" 2>&1
    check "apt install des nouveaux paquets" grep -q "^Setting up yast2-network-deb12" "$STATE/upgrade.log"
    check "aucune erreur apt" bash -c "! grep -qE '^(E:|dpkg: error)' $STATE/upgrade.log"
    check "toutes les versions en ~deb12+2" bash -c \
      "dpkg-query -W -f '\${Version}\n' \$(dpkg-query -W -f '\${Package}\n' '*-deb12' | grep -v devtools) | grep -v '~deb12+2' | grep -q . && exit 1 || exit 0"
    check "gems fournies par les paquets" bash -c "! gem list -i cheetah && ruby -e 'require \"cheetah\"; require \"cfa/base_model\"'"
    check "yast lan list marche" yast_works
    check_network
    ;;
  remove)
    our_packages > "$STATE/packages.txt"
    xargs -a "$STATE/packages.txt" dpkg -L | sort -u > "$STATE/files.txt"
    xargs -a "$STATE/packages.txt" apt-get remove -y -q > "$STATE/remove.log" 2>&1
    check "apt remove" bash -c "! grep -qE '^(E:|dpkg: error)' $STATE/remove.log"
    left=$(while read -r f; do [ -f "$f" ] && ! grep -qx "$f" <(cat /var/lib/dpkg/info/*.conffiles 2>/dev/null) && echo "$f"; done < "$STATE/files.txt")
    [ -n "$left" ] && printf '      reste : %s\n' $left | head -20
    check "plus aucun fichier des paquets (hors fichiers de configuration)" test -z "$left"
    check "commande yast retirée" bash -c "! command -v yast"
    check_network
    ;;
  purge)
    xargs -a "$STATE/packages.txt" dpkg --purge > "$STATE/purge.log" 2>&1
    check "dpkg --purge" bash -c "! grep -qE 'dpkg: error' $STATE/purge.log"
    check "plus aucun paquet en état rc" bash -c "! dpkg -l '*-deb12' 2>/dev/null | grep -q '^rc'"
    for d in /etc/YaST2 /usr/share/YaST2 /usr/lib/YaST2 /var/lib/YaST2; do
      if [ -e "$d" ]; then
        echo "      reste : $d ($(find "$d" | wc -l) entrées)"
        find "$d" -type f | head -5 | sed 's/^/        /'
      fi
    done
    check "plus de répertoire YaST dans /etc, /usr, /var/lib" bash -c \
      "! ls -d /etc/YaST2 /usr/share/YaST2 /usr/lib/YaST2 /var/lib/YaST2 2>/dev/null | grep -q ."
    check "journaux /var/log/YaST2 retirés" test ! -e /var/log/YaST2
    check_network
    ;;
  install)
    apt-get install -y -q "$DEBS"/*.deb > "$STATE/install.log" 2>&1
    check "apt install sur un système sans YaST" grep -q "^Setting up yast2-network-deb12" "$STATE/install.log"
    check "aucune erreur apt" bash -c "! grep -qE '^(E:|dpkg: error)' $STATE/install.log"
    check "yast lan list marche" yast_works
    check "apt check (dépendances cohérentes)" apt-get check
    check_network
    ;;
  *)
    echo "usage: $0 snapshot|upgrade|remove|purge|install"; exit 2 ;;
esac
exit $FAILED
