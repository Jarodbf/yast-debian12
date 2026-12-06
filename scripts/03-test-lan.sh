#!/bin/bash
# Step 3 — runs "yast2 lan" in ncurses, then copies the logs to /work/logs.
# Run in the container, from an interactive terminal (docker start -ai yast-deb12).
#   bash /work/scripts/03-test-lan.sh
set -u
LOGS=/work/logs
mkdir -p "$LOGS" /var/log/YaST2
: > /var/log/YaST2/y2log

export LANG=${LANG:-C.UTF-8}
export TERM=${TERM:-xterm}

# stderr is redirected so that it does not spoil the ncurses screen
yast2 lan 2> "$LOGS/03-lan-stderr.txt"
rc=$?

cp /var/log/YaST2/y2log "$LOGS/03-y2log-lan.txt"
echo "yast2 lan finished (code $rc). Logs:"
echo "  $LOGS/03-y2log-lan.txt"
echo "  $LOGS/03-lan-stderr.txt"
