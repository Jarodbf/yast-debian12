#!/bin/bash
# Étape 4a — vérifie la lecture de /etc/network/interfaces dans "yast2 lan".
#
# Installe temporairement une configuration de démonstration (celle des tests
# rspec), lance yast2 lan, puis remet la configuration d'origine.
# Rien n'est appliqué au réseau : ni ifup/ifdown, et l'écriture est encore
# désactivée dans le backend ifupdown.
#
#   bash /work/scripts/04-test-lecture.sh
set -u
LOGS=/work/logs
DEMO=/work/src/yast-network/test/data/ifupdown/full/etc
BACKUP=/root/network-backup-$(date +%Y%m%d-%H%M%S)

mkdir -p "$LOGS" /var/log/YaST2 "$BACKUP"
cp -a /etc/network "$BACKUP/" 2>/dev/null
cp -a /etc/resolv.conf "$BACKUP/" 2>/dev/null
echo "Configuration d'origine sauvegardée dans $BACKUP"

restore() {
  rm -rf /etc/network
  cp -a "$BACKUP/network" /etc/ 2>/dev/null || mkdir -p /etc/network
  # /etc/resolv.conf est géré par Docker : on remet son contenu, pas le fichier
  [ -f "$BACKUP/resolv.conf" ] && cat "$BACKUP/resolv.conf" > /etc/resolv.conf
  echo "Configuration d'origine remise en place."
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
echo "yast2 lan terminé (code $rc). Journaux :"
echo "  $LOGS/04-y2log-lan.txt"
echo "  $LOGS/04-lan-stderr.txt"
