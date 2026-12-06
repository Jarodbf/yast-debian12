#!/bin/bash
# Step 4b — checks the writing of /etc/network/interfaces by "yast2 lan".
#
# 1. installs the demo configuration (the one of the rspec tests)
# 2. runs yast2 lan in an empty network namespace (unshare --net):
#    ifdown/ifup really run, but without touching the container's eth0
# 3. saves the differences made by YaST in /work/logs/05-diff.txt
# 4. puts the original configuration back
#
#   bash /work/scripts/05-test-write.sh
set -u
LOGS=/work/logs
DEMO=/work/src/yast-network/test/data/ifupdown/full/etc
BACKUP=/root/network-backup-$(date +%Y%m%d-%H%M%S)
BEFORE=/root/network-demo-before

mkdir -p "$LOGS" /var/log/YaST2 "$BACKUP"
cp -a /etc/network "$BACKUP/" 2>/dev/null
cp -a /etc/resolv.conf "$BACKUP/" 2>/dev/null
cp -a /etc/hostname "$BACKUP/" 2>/dev/null
echo "Original configuration saved in $BACKUP"

restore() {
  rm -rf /etc/network
  cp -a "$BACKUP/network" /etc/ 2>/dev/null || mkdir -p /etc/network
  # /etc/resolv.conf and /etc/hostname are managed by Docker: the content is restored
  [ -f "$BACKUP/resolv.conf" ] && cat "$BACKUP/resolv.conf" > /etc/resolv.conf
  [ -f "$BACKUP/hostname" ] && cat "$BACKUP/hostname" > /etc/hostname
  echo "Original configuration restored."
}
trap restore EXIT

rm -rf /etc/network/interfaces.d
mkdir -p /etc/network/interfaces.d
cp "$DEMO/network/interfaces" /etc/network/interfaces
cp "$DEMO/network/interfaces.d/"* /etc/network/interfaces.d/
cat "$DEMO/resolv.conf" > /etc/resolv.conf

rm -rf "$BEFORE" && mkdir -p "$BEFORE"
cp -a /etc/network "$BEFORE/"
cp /etc/resolv.conf "$BEFORE/resolv.conf"

cat <<'TXT'

In yast2 lan, do for example:
  - eth1: Edit -> Statically Assigned IP Address 10.0.0.5 / 24 -> Next
  - wlan0: Delete
  - Hostname/DNS tab: add a DNS server 192.168.1.53
  - Routing tab: add a route 10.5.0.0/16 via 192.168.1.254 on eth0
  then OK (F10). Press Enter to start YaST.
TXT
read -r _

: > /var/log/YaST2/y2log
export LANG=${LANG:-C.UTF-8}
export TERM=${TERM:-xterm}

unshare --net -- yast2 lan 2> "$LOGS/05-lan-stderr.txt"
rc=$?

cp /var/log/YaST2/y2log "$LOGS/05-y2log-lan.txt"
{
  echo "### diff -ru (before -> after yast2 lan)"
  diff -ru "$BEFORE/network" /etc/network
  echo "### resolv.conf"
  diff -u "$BEFORE/resolv.conf" /etc/resolv.conf
} > "$LOGS/05-diff.txt" 2>&1

echo
echo "yast2 lan finished (code $rc). Results:"
echo "  $LOGS/05-diff.txt       (changes written by YaST)"
echo "  $LOGS/05-y2log-lan.txt"
echo "  $LOGS/05-lan-stderr.txt"
