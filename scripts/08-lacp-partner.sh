#!/bin/bash
# Step 6 — LACP partner to test an 802.3ad bond configured by YaST.
#
# Acts as the switch: the cards enp0s16 (internal network lacp-a) and
# enp0s17 (lacp-b) are moved into the "lacppeer" network namespace and
# aggregated in 802.3ad (bondp, 192.168.70.2/24). On the other side, YaST
# configures bond1 with enp0s9 (lacp-a) and enp0s10 (lacp-b).
# The ports are in promiscuous mode: VirtualBox's internal network only delivers
# frames to the original MAC address of a card, not to the bond's.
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
    echo "LACP partner ready: bondp 192.168.70.2/24 ($PORTS)"
    ;;
  down)
    # deleting the namespace gives the cards back to the system
    ip netns del "$NS" 2>/dev/null
    echo "LACP partner stopped"
    ;;
  status)
    ip netns exec "$NS" cat /proc/net/bonding/bondp
    ;;
  *)
    echo "usage: $0 up|down|status" >&2
    exit 1
    ;;
esac
