#!/bin/bash
# Étape 6 — partenaire LACP pour tester un bond 802.3ad configuré par YaST.
#
# Joue le rôle du switch : les cartes enp0s16 (réseau interne lacp-a) et
# enp0s17 (lacp-b) sont déplacées dans l'espace de noms réseau "lacppeer" et
# agrégées en 802.3ad (bondp, 192.168.70.2/24). En face, YaST configure bond1
# avec enp0s9 (lacp-a) et enp0s10 (lacp-b).
# Les ports sont en mode promiscuité : le réseau interne de VirtualBox ne livre
# les trames qu'à l'adresse MAC d'origine d'une carte, pas à celle du bond.
#
#   bash 08-lacp-partner.sh up|down|status
NS=lacppeer
PORTS="enp0s16 enp0s17"

case "$1" in
  up)
    ip netns add "$NS" 2>/dev/null
    for p in $PORTS; do
      nmcli device set "$p" managed no 2>/dev/null
      ip link show "$p" >/dev/null 2>&1 && ip link set "$p" netns "$NS"
    done
    ip netns exec "$NS" sh -e -c "
      ip link set lo up
      ip link show bondp >/dev/null 2>&1 || ip link add bondp type bond mode 802.3ad \
        lacp_rate fast miimon 100 xmit_hash_policy layer3+4
      for p in $PORTS; do ip link set \$p down; ip link set \$p master bondp; ip link set \$p promisc on; done
      ip link set bondp up
      ip addr replace 192.168.70.2/24 dev bondp
    "
    echo "partenaire LACP prêt : bondp 192.168.70.2/24 ($PORTS)"
    ;;
  down)
    # supprimer l'espace de noms rend les cartes au système
    ip netns del "$NS" 2>/dev/null
    echo "partenaire LACP arrêté"
    ;;
  status)
    ip netns exec "$NS" cat /proc/net/bonding/bondp
    ;;
  *)
    echo "usage: $0 up|down|status" >&2
    exit 1
    ;;
esac
