#!/bin/bash
# Étape 4b — vérifie l'écriture de /etc/network/interfaces par "yast2 lan".
#
# 1. installe la configuration de démonstration (celle des tests rspec)
# 2. lance yast2 lan dans un espace de noms réseau vide (unshare --net) :
#    ifdown/ifup s'exécutent vraiment, mais sans toucher l'eth0 du conteneur
# 3. enregistre les différences produites par YaST dans /work/logs/05-diff.txt
# 4. remet la configuration d'origine
#
#   bash /work/scripts/05-test-ecriture.sh
set -u
LOGS=/work/logs
DEMO=/work/src/yast-network/test/data/ifupdown/full/etc
BACKUP=/root/network-backup-$(date +%Y%m%d-%H%M%S)
BEFORE=/root/network-demo-before

mkdir -p "$LOGS" /var/log/YaST2 "$BACKUP"
cp -a /etc/network "$BACKUP/" 2>/dev/null
cp -a /etc/resolv.conf "$BACKUP/" 2>/dev/null
cp -a /etc/hostname "$BACKUP/" 2>/dev/null
echo "Configuration d'origine sauvegardée dans $BACKUP"

restore() {
  rm -rf /etc/network
  cp -a "$BACKUP/network" /etc/ 2>/dev/null || mkdir -p /etc/network
  # /etc/resolv.conf et /etc/hostname sont gérés par Docker : on remet le contenu
  [ -f "$BACKUP/resolv.conf" ] && cat "$BACKUP/resolv.conf" > /etc/resolv.conf
  [ -f "$BACKUP/hostname" ] && cat "$BACKUP/hostname" > /etc/hostname
  echo "Configuration d'origine remise en place."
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

cat <<'EOF'

Dans yast2 lan, fais par exemple :
  - eth1 : Edit -> Statically Assigned IP Address 10.0.0.5 / 24 -> Next
  - wlan0 : Delete
  - onglet Hostname/DNS : ajoute un serveur DNS 192.168.1.53
  - onglet Routing : ajoute une route 10.5.0.0/16 via 192.168.1.254 sur eth0
  puis OK (F10). Appuie sur Entrée pour lancer YaST.
EOF
read -r _

: > /var/log/YaST2/y2log
export LANG=${LANG:-C.UTF-8}
export TERM=${TERM:-xterm}

unshare --net -- yast2 lan 2> "$LOGS/05-lan-stderr.txt"
rc=$?

cp /var/log/YaST2/y2log "$LOGS/05-y2log-lan.txt"
{
  echo "### diff -ru (avant -> après yast2 lan)"
  diff -ru "$BEFORE/network" /etc/network
  echo "### resolv.conf"
  diff -u "$BEFORE/resolv.conf" /etc/resolv.conf
} > "$LOGS/05-diff.txt" 2>&1

echo
echo "yast2 lan terminé (code $rc). Résultats :"
echo "  $LOGS/05-diff.txt       (modifications écrites par YaST)"
echo "  $LOGS/05-y2log-lan.txt"
echo "  $LOGS/05-lan-stderr.txt"
