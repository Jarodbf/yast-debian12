#!/bin/bash
# Étape 3 — lance "yast2 lan" en ncurses, puis copie les journaux dans /work/logs.
# À lancer dans le conteneur, depuis un terminal interactif (docker start -ai yast-deb12).
#   bash /work/scripts/03-test-lan.sh
set -u
LOGS=/work/logs
mkdir -p "$LOGS" /var/log/YaST2
: > /var/log/YaST2/y2log

export LANG=${LANG:-C.UTF-8}
export TERM=${TERM:-xterm}

# stderr est redirigé pour ne pas abîmer l'écran ncurses
yast2 lan 2> "$LOGS/03-lan-stderr.txt"
rc=$?

cp /var/log/YaST2/y2log "$LOGS/03-y2log-lan.txt"
echo "yast2 lan terminé (code $rc). Journaux :"
echo "  $LOGS/03-y2log-lan.txt"
echo "  $LOGS/03-lan-stderr.txt"
