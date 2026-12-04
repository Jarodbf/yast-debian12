#!/bin/bash
# Étape 6 — tests réels du DNS et du nom d'hôte de yast2 lan sur la VM Debian 12.
#
# Passe par la vraie ligne de commande (yast dns edit) ; la politique DNS
# (choix de l'onglet « Modifier la configuration DNS ») est réglée par le code
# de YaST, comme le fait l'onglet. resolvconf puis systemd-resolved sont
# installés le temps de leur test, puis retirés. La configuration DNS et le nom
# d'hôte d'origine sont remis à la fin.
#
#   SRC=/root/yast-network-src/src bash 09-dns-tests.sh   (SRC : sources à tester, facultatif)
export LANG=C.UTF-8 TERM=dumb DEBIAN_FRONTEND=noninteractive
[ -n "$SRC" ] && export Y2DIR="$SRC"
BACKUP=/root/dns-backup-$(date +%H%M%S)
POLICY_FILE=/etc/YaST2/debian-network.conf
FAILED=0

check() { # check "label" command...
  local label=$1; shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $label"; else echo "FAIL  $label"; FAILED=1; fi
}
set_policy() {
  ruby -e '
    require "yast"; require "y2network/config"; require "y2network/config_writer"
    Yast.import "Lan"
    old = Y2Network::Config.from(:ifupdown).config
    cfg = old.copy
    cfg.dns.resolv_conf_policy = ARGV[0].to_s
    Yast::Lan.write_only = true
    Y2Network::ConfigWriter.for(:ifupdown).write(cfg, old, only: [:dns])
  ' "$1"
}
yast_dns() { timeout 180 yast dns edit "$@" >/dev/null 2>&1; }
dns_works() { getent ahosts deb.debian.org; }
restore_resolv_conf() {
  rm -f /etc/resolv.conf
  cp "$BACKUP/resolv.conf" /etc/resolv.conf
}
drop_dns_options() { sed -i '/^\s*dns-\(nameservers\|search\)/d' /etc/network/interfaces.d/* /etc/network/interfaces; }

mkdir -p "$BACKUP"
cp -a /etc/resolv.conf /etc/hostname /etc/hosts "$BACKUP/"
[ -f "$POLICY_FILE" ] && cp -a "$POLICY_FILE" "$BACKUP/"
servers=$(awk '/^nameserver/ {print $2; exit}' /etc/resolv.conf)
echo "sauvegarde dans $BACKUP ; premier serveur DNS : $servers"

echo "===== Politique par défaut, /etc/resolv.conf simple"
set_policy auto
yast_dns nameserver1="$servers" nameserver2=9.9.9.9
check "9.9.9.9 écrit dans /etc/resolv.conf" grep -q '^nameserver 9.9.9.9' /etc/resolv.conf
check "premier serveur conservé" grep -q "^nameserver $servers" /etc/resolv.conf
check "le DNS fonctionne" dns_works

echo "===== Seulement manuellement"
set_policy ""
check "choix enregistré (DNS_POLICY=\"\")" grep -q '^DNS_POLICY=""' "$POLICY_FILE"
cp /etc/resolv.conf /tmp/resolv.before
yast_dns nameserver3=8.8.8.8
check "yast dns edit ne touche pas /etc/resolv.conf" cmp -s /tmp/resolv.before /etc/resolv.conf
check "aucune option dns-* ajoutée" sh -c "! grep -rq 'dns-nameservers' /etc/network/interfaces /etc/network/interfaces.d"

echo "===== Nom d'hôte"
old_hostname=$(cat /etc/hostname)
yast_dns hostname=deb12-yast-test
check "/etc/hostname = deb12-yast-test" grep -qx 'deb12-yast-test' /etc/hostname
check "hostname = deb12-yast-test" sh -c '[ "$(hostname)" = deb12-yast-test ]'
yast_dns hostname="$old_hostname"
check "nom d'hôte remis ($old_hostname)" sh -c "[ \"\$(hostname)\" = \"$old_hostname\" ] && grep -qx \"$old_hostname\" /etc/hostname"

echo "===== resolvconf (politique par défaut)"
set_policy auto
apt-get install -y -q resolvconf >/dev/null 2>&1
check "resolvconf installé, /etc/resolv.conf en lien" test -L /etc/resolv.conf
yast_dns nameserver1="$servers" nameserver2=9.9.9.9
check "dns-nameservers écrit dans un bloc iface" grep -rq 'dns-nameservers .*9.9.9.9' /etc/network/interfaces /etc/network/interfaces.d
check "9.9.9.9 dans le resolv.conf généré" grep -q '^nameserver 9.9.9.9' /etc/resolv.conf
check "le DNS fonctionne" dns_works
apt-get purge -y -q resolvconf >/dev/null 2>&1
drop_dns_options
restore_resolv_conf

echo "===== systemd-resolved (politique par défaut)"
apt-get install -y -q systemd-resolved >/dev/null 2>&1
check "systemd-resolved actif, /etc/resolv.conf en lien" sh -c 'systemctl is-active -q systemd-resolved && test -L /etc/resolv.conf'
yast_dns nameserver1="$servers" nameserver2=9.9.9.9
check "fichier /etc/systemd/resolved.conf.d/50-yast.conf écrit" grep -q '^DNS=.*9.9.9.9' /etc/systemd/resolved.conf.d/50-yast.conf
check "9.9.9.9 vu par resolvectl" sh -c 'resolvectl dns | grep -q 9.9.9.9'
check "le DNS fonctionne" dns_works
apt-get purge -y -q systemd-resolved >/dev/null 2>&1
rm -f /etc/systemd/resolved.conf.d/50-yast.conf
restore_resolv_conf

echo "===== Remise en état"
cp -a "$BACKUP/hostname" "$BACKUP/hosts" /etc/
hostname "$(cat /etc/hostname)"
if [ -f "$BACKUP/debian-network.conf" ]; then cp -a "$BACKUP/debian-network.conf" "$POLICY_FILE"; else rm -f "$POLICY_FILE"; fi
check "DNS d'origine fonctionne" dns_works
exit $FAILED
