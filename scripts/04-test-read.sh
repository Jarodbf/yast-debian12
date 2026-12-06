#!/bin/bash
# Step 4a — checks the reading of /etc/network/interfaces in "yast2 lan".
#
# Temporarily installs a demo configuration (the one of the rspec tests),
# runs yast2 lan, then puts the original configuration back.
# Nothing is applied to the network: no ifup/ifdown, and writing is still
# disabled in the ifupdown backend.
#
#   bash /work/scripts/04-test-read.sh
set -u
LOGS=/work/logs
DEMO=/work/src/yast-network/test/data/ifupdown/full/etc
BACKUP=/root/network-backup-$(date +%Y%m%d-%H%M%S)

mkdir -p "$LOGS" /var/log/YaST2 "$BACKUP"
cp -a /etc/network "$BACKUP/" 2>/dev/null
cp -a /etc/resolv.conf "$BACKUP/" 2>/dev/null
echo "Original configuration saved in $BACKUP"

restore() {
  rm -rf /etc/network
  cp -a "$BACKUP/network" /etc/ 2>/dev/null || mkdir -p /etc/network
  # /etc/resolv.conf is managed by Docker: its content is restored, not the file
  [ -f "$BACKUP/resolv.conf" ] && cat "$BACKUP/resolv.conf" > /etc/resolv.conf
  echo "Original configuration restored."
}
trap restore EXIT

mkdir -p /etc/network/interfaces.d
cp "$DEMO/network/interfaces" /etc/network/interfaces
cp "$DEMO/network/interfaces.d/"* /etc/network/interfaces.d/
cat "$DEMO/resolv.conf" > /etc/resolv.conf

: > /var/log/YaST2/y2log
export LANG=${LANG:-C.UTF-8}
export TERM=${TERM:-xterm}

yast2 lan 2> "$LOGS/04-lan-stderr.txt"
rc=$?

cp /var/log/YaST2/y2log "$LOGS/04-y2log-lan.txt"
echo "yast2 lan finished (code $rc). Logs:"
echo "  $LOGS/04-y2log-lan.txt"
echo "  $LOGS/04-lan-stderr.txt"
