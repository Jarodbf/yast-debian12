#!/bin/bash
# Step 6 — real tests of the DNS and host name settings of yast2 lan on the Debian 12 VM.
#
# Uses the real command line (yast dns edit); the DNS policy (choice of the
# "Modify DNS Configuration" field) is set by the YaST code, as the tab does.
# resolvconf then systemd-resolved are installed for their test, then removed.
# The original DNS configuration and host name are put back at the end.
#
#   SRC=/root/yast-network-src/src bash 09-dns-tests.sh   (SRC: sources to test, optional)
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
echo "backup in $BACKUP; first DNS server: $servers"

echo "===== Default policy, plain /etc/resolv.conf"
set_policy auto
yast_dns nameserver1="$servers" nameserver2=9.9.9.9
check "9.9.9.9 written to /etc/resolv.conf" grep -q '^nameserver 9.9.9.9' /etc/resolv.conf
check "first server kept" grep -q "^nameserver $servers" /etc/resolv.conf
check "DNS works" dns_works

echo "===== Only manually"
set_policy ""
check "choice saved (DNS_POLICY=\"\")" grep -q '^DNS_POLICY=""' "$POLICY_FILE"
cp /etc/resolv.conf /tmp/resolv.before
yast_dns nameserver3=8.8.8.8
check "yast dns edit does not touch /etc/resolv.conf" cmp -s /tmp/resolv.before /etc/resolv.conf
check "no dns-* option added" sh -c "! grep -rq 'dns-nameservers' /etc/network/interfaces /etc/network/interfaces.d"

echo "===== Host name"
old_hostname=$(cat /etc/hostname)
yast_dns hostname=deb12-yast-test
check "/etc/hostname = deb12-yast-test" grep -qx 'deb12-yast-test' /etc/hostname
check "hostname = deb12-yast-test" sh -c '[ "$(hostname)" = deb12-yast-test ]'
yast_dns hostname="$old_hostname"
check "host name restored ($old_hostname)" sh -c "[ \"\$(hostname)\" = \"$old_hostname\" ] && grep -qx \"$old_hostname\" /etc/hostname"

echo "===== resolvconf (default policy)"
set_policy auto
apt-get install -y -q resolvconf >/dev/null 2>&1
check "resolvconf installed, /etc/resolv.conf is a link" test -L /etc/resolv.conf
yast_dns nameserver1="$servers" nameserver2=9.9.9.9
check "dns-nameservers written in an iface stanza" grep -rq 'dns-nameservers .*9.9.9.9' /etc/network/interfaces /etc/network/interfaces.d
check "9.9.9.9 in the generated resolv.conf" grep -q '^nameserver 9.9.9.9' /etc/resolv.conf
check "DNS works" dns_works
apt-get purge -y -q resolvconf >/dev/null 2>&1
drop_dns_options
restore_resolv_conf

echo "===== systemd-resolved (default policy)"
apt-get install -y -q systemd-resolved >/dev/null 2>&1
check "systemd-resolved active, /etc/resolv.conf is a link" sh -c 'systemctl is-active -q systemd-resolved && test -L /etc/resolv.conf'
yast_dns nameserver1="$servers" nameserver2=9.9.9.9
check "file /etc/systemd/resolved.conf.d/50-yast.conf written" grep -q '^DNS=.*9.9.9.9' /etc/systemd/resolved.conf.d/50-yast.conf
check "9.9.9.9 seen by resolvectl" sh -c 'resolvectl dns | grep -q 9.9.9.9'
check "DNS works" dns_works
apt-get purge -y -q systemd-resolved >/dev/null 2>&1
rm -f /etc/systemd/resolved.conf.d/50-yast.conf
restore_resolv_conf

echo "===== Restore"
cp -a "$BACKUP/hostname" "$BACKUP/hosts" /etc/
hostname "$(cat /etc/hostname)"
if [ -f "$BACKUP/debian-network.conf" ]; then cp -a "$BACKUP/debian-network.conf" "$POLICY_FILE"; else rm -f "$POLICY_FILE"; fi
check "original DNS works" dns_works
exit $FAILED
