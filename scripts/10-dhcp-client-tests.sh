#!/bin/bash
# Étape 6 — tests réels des options du client DHCP de yast2 lan (onglet
# « Options globales ») sur la VM Debian 12.
#
# Prérequis : serveur DHCP VirtualBox sur le réseau yasttest, qui annonce aussi
# une passerelle (option 3 = 192.168.50.254) ; 07-vm-scenarios.rb dans /root.
# enp0s8 passe en DHCP le temps du test (avec « metric 100 » pour ne pas
# gêner la route par défaut d'enp0s3), puis revient en statique.
#
#   SRC="/root/yast-network-src/src:/root/yast2-src/library/network/src" bash 10-dhcp-client-tests.sh
export LANG=C.UTF-8 TERM=dumb DEBIAN_FRONTEND=noninteractive
[ -n "$SRC" ] && export Y2DIR="$SRC"
IF=enp0s8
STANZA=/etc/network/interfaces.d/$IF
HOOK=/etc/dhcp/dhclient-enter-hooks.d/yast-no-default-route
FAILED=0

check() {
  local label=$1; shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $label"; else echo "FAIL  $label"; FAILED=1; fi
}
# The way the "DHCP Client Options" of yast2 lan are stored (NetworkConfig.DHCP
# + NetworkConfig.Write, as Lan.Write does)
set_options() { # hostname client_id default_route(yes|no)
  ruby -e '
    require "yast"
    Yast.import "NetworkConfig"
    Yast::NetworkConfig.Read
    d = Yast::NetworkConfig.DHCP
    d["DHCLIENT_HOSTNAME_OPTION"] = ARGV[0].to_s
    d["DHCLIENT_CLIENT_ID"] = ARGV[1].to_s
    d["DHCLIENT_SET_DEFAULT_ROUTE"] = (ARGV[2] == "yes")
    Yast::NetworkConfig.Write
  ' "$1" "$2" "$3"
}
# Restarts the DHCP client of enp0s8 and captures its DHCP request
renew_and_capture() {
  ifdown "$IF" >/dev/null 2>&1
  # tcpdump cannot attach to a card that ifdown has just set down
  ip link set "$IF" up
  sleep 2
  timeout 25 tcpdump -i "$IF" -n -vvv -c 4 'udp port 67 or udp port 68' > /tmp/dhcp.cap 2>/tmp/dhcp.err &
  sleep 2
  ifup "$IF" >/dev/null 2>&1
  wait
}

apt-get install -y -q tcpdump >/dev/null 2>&1
rm -f /etc/sysconfig/network/dhcp     # left over by the SUSE code before the fix
cp -a /etc/dhcp/dhclient.conf /root/dhclient.conf.before-test

echo "===== enp0s8 en DHCP"
ruby /root/07-vm-scenarios.rb dhcp-live 2>&1 | grep -E '^(PASS|FAIL)'
grep -q '^\s*metric' "$STANZA" || sed -i "/^iface $IF inet dhcp/a\    metric 100" "$STANZA"

echo "===== Réglages Debian par défaut (nom d'hôte envoyé, route par défaut acceptée)"
set_options AUTO "" yes
renew_and_capture
check "le nom d'hôte de la machine est envoyé ($(hostname))" grep -q "Hostname.*\"$(hostname)\"" /tmp/dhcp.cap
check "route par défaut reçue par DHCP (via 192.168.50.254, metric 100)" sh -c "ip route | grep -q 'default via 192.168.50.254 dev $IF'"
check "pas de fichier /etc/sysconfig/network/dhcp" test ! -e /etc/sysconfig/network/dhcp

echo "===== Nom d'hôte et identifiant choisis, sans route par défaut"
set_options yast-dhcp-test yast-test-id no
check "dhclient.conf : send host-name \"yast-dhcp-test\"" grep -qx 'send host-name "yast-dhcp-test";' /etc/dhcp/dhclient.conf
check "dhclient.conf : send dhcp-client-identifier \"yast-test-id\"" grep -qx 'send dhcp-client-identifier "yast-test-id";' /etc/dhcp/dhclient.conf
check "dhclient.conf : plus de send host-name = gethostname()" sh -c "! grep -q '^send host-name = gethostname' /etc/dhcp/dhclient.conf"
check "crochet $HOOK écrit" grep -q 'unset new_routers' "$HOOK"
renew_and_capture
check "le nom yast-dhcp-test est envoyé" grep -q 'Hostname.*"yast-dhcp-test"' /tmp/dhcp.cap
# tcpdump shows the first byte ("y" = 121) as a hardware type, then "ast-test-id" in hexadecimal
check "l'identifiant yast-test-id est envoyé" grep -q 'Client-ID.*hardware-type 121, 61:73:74:2d:74:65:73:74:2d:69:64' /tmp/dhcp.cap
check "bail obtenu malgré tout" sh -c "ip -4 -br a show $IF | grep -q '192.168.50.1[0-9][0-9]'"
check "aucune route par défaut via $IF" sh -c "! ip route | grep -q 'default via 192.168.50.254'"
check "NetworkConfig relit les mêmes valeurs" ruby -e '
  require "yast"; Yast.import "NetworkConfig"; Yast::NetworkConfig.Read
  d = Yast::NetworkConfig.DHCP
  exit(d["DHCLIENT_HOSTNAME_OPTION"] == "yast-dhcp-test" && d["DHCLIENT_CLIENT_ID"] == "yast-test-id" &&
       d["DHCLIENT_SET_DEFAULT_ROUTE"] == false ? 0 : 1)'
check "pas de fichier /etc/sysconfig/network/dhcp" test ! -e /etc/sysconfig/network/dhcp

echo "===== Retour aux réglages Debian par défaut"
set_options AUTO "" yes
check "dhclient.conf identique à l'original" cmp -s /root/dhclient.conf.before-test /etc/dhcp/dhclient.conf
check "crochet supprimé" test ! -e "$HOOK"

echo "===== enp0s8 de nouveau en statique"
sed -i '/^\s*metric 100$/d' "$STANZA"
ruby /root/07-vm-scenarios.rb static 2>&1 | grep -E '^(PASS|FAIL)'
check "plus de route par défaut via $IF" sh -c "! ip route | grep -q 'dev $IF.*default\|default.*dev $IF'"
exit $FAILED
