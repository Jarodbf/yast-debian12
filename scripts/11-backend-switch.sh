#!/bin/bash
# Step 6 — real tests of the network backend switch of yast2 lan on the Debian 12
# VM ("Global Options" tab, "Network Setup Method").
#
# Phases (each run on its own, enp0s3 = SSH access changes manager):
#   start      backup + automatic rollback in 20 min (systemd-run)
#   nm         ifupdown -> NetworkManager
#   nm-check   checks (after a reboot for example)
#   ifupdown   NetworkManager -> ifupdown
#   none       ifupdown -> network disabled, then ifupdown -> ifupdown
#   finish     original state (NetworkManager enabled again), rollback cancelled
#
#   SRC=/root/yast-network-src/src bash 11-backend-switch.sh <phase>
export LANG=C.UTF-8 TERM=dumb
[ -n "$SRC" ] && export Y2DIR="$SRC"
BACKUP=/root/backend-backup
PARKING=/etc/network/interfaces.yast-nm
FAILED=0

check() {
  local label=$1; shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $label"; else echo "FAIL  $label"; FAILED=1; fi
}
# What yast2 lan does when the backend is changed: write with the writer of
# the new backend, then select / activate the network service
switch_to() {
  ruby -e '
    require "yast"; require "y2network/config"; require "y2network/config_writer"
    Yast.import "Lan"; Yast.import "NetworkService"
    Yast::Lan.write_only = false
    # as yast2 lan: the NetworkManager profiles are read when it is the backend
    old = Y2Network::Config.from(Y2Network::Config.system_source).config
    old.backend = Yast::NetworkService.cached_name || :none
    cfg = old.copy
    cfg.backend = ARGV[0].to_sym
    result = cfg.write(original: old)
    result.issues.to_a.each { |i| puts "      issue: #{i.message}" }
    if Yast::NetworkService.use(cfg.backend.id)
      Yast::NetworkService.ReloadOrRestart
    else
      Yast::NetworkService.disable
    end
    Yast::NetworkService.reset!
    Yast::NetworkService.Read
    puts "      NetworkService backend now: #{Yast::NetworkService.cached_name.inspect}"
  ' "$1"
}
nm_state() { nmcli -t -f DEVICE,STATE dev | grep "^$1:" | cut -d: -f2; }
has_addr() { ip -4 -br a show "$1" | grep -q "$2"; }
wait_for() { for _ in $(seq 1 30); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }

case "$1" in
  start)
    rm -rf "$BACKUP"; mkdir -p "$BACKUP"
    cp -a /etc/network "$BACKUP/"
    cp -a /etc/NetworkManager "$BACKUP/"
    cat > /root/backend-rollback.sh <<EOF
#!/bin/bash
# Automatic rollback of the backend switch test
rm -rf /etc/network /etc/NetworkManager
cp -a $BACKUP/network $BACKUP/NetworkManager /etc/
systemctl enable networking NetworkManager
systemctl restart NetworkManager
ifup enp0s3; ifup -a
EOF
    chmod +x /root/backend-rollback.sh
    systemd-run --on-active=1200 --unit=yast-rollback /root/backend-rollback.sh
    echo "backup in $BACKUP; automatic rollback in 20 min (yast-rollback.timer)"
    ;;
  nm)
    switch_to network_manager
    ;&
  nm-check)
    check "networking.service disabled" sh -c "! systemctl is-enabled -q networking"
    check "NetworkManager active" systemctl is-active -q NetworkManager
    check "ifupdown stanzas parked ($PARKING)" grep -q '### YaST: enp0s8 from' "$PARKING"
    check "/etc/network/interfaces no longer configures enp0s3" sh -c "! grep -q 'iface enp0s3' /etc/network/interfaces"
    check "NetworkManager file of enp0s8" sh -c "grep -lq 'interface-name=enp0s8' /etc/NetworkManager/system-connections/*"
    check "enp0s8 managed by NetworkManager" wait_for sh -c "nmcli -t -f DEVICE,STATE dev | grep -q '^enp0s8:connected$'"
    check "enp0s8 has 192.168.50.1 (NetworkManager)" wait_for has_addr enp0s8 192.168.50.1/24
    check "enp0s3 managed by NetworkManager, 10.0.2.15" sh -c "nmcli -t -f DEVICE,STATE dev | grep -q '^enp0s3:connected$' && ip -4 -br a show enp0s3 | grep -q 10.0.2.15"
    check "DNS works" getent ahosts deb.debian.org
    ;;
  ifupdown)
    switch_to ifupdown
    check "stanzas put back" sh -c "test ! -e $PARKING && grep -q 'iface enp0s8' /etc/network/interfaces.d/enp0s8 && grep -q 'iface enp0s3' /etc/network/interfaces"
    check "networking.service enabled" systemctl is-enabled -q networking
    check "NetworkManager stopped and disabled (as on SUSE)" sh -c "! systemctl is-active -q NetworkManager && ! systemctl is-enabled -q NetworkManager"
    check "enp0s8 managed by ifupdown, 192.168.50.1" wait_for sh -c "ifquery --state | grep -q '^enp0s8=' && ip -4 -br a show enp0s8 | grep -q 192.168.50.1/24"
    check "enp0s3 managed by ifupdown, 10.0.2.15" wait_for sh -c "ifquery --state | grep -q '^enp0s3=' && ip -4 -br a show enp0s3 | grep -q 10.0.2.15"
    check "DNS works" getent ahosts deb.debian.org
    ;;
  none)
    switch_to none
    check "networking.service disabled" sh -c "! systemctl is-enabled -q networking"
    check "ifupdown configuration kept" grep -q 'iface enp0s8' /etc/network/interfaces.d/enp0s8
    check "no /etc/sysconfig/network/ifcfg-* file" sh -c "! ls /etc/sysconfig/network/ifcfg-* 2>/dev/null | grep -q ."
    check "interfaces left in place (nothing is shut down)" has_addr enp0s8 192.168.50.1/24
    switch_to ifupdown
    check "back to ifupdown: networking.service enabled" systemctl is-enabled -q networking
    ;;
  finish)
    systemctl enable --now NetworkManager >/dev/null 2>&1
    systemctl stop yast-rollback.timer 2>/dev/null
    check "NetworkManager enabled again (original state)" systemctl is-active -q NetworkManager
    check "NetworkManager leaves enp0s8 to ifupdown" sh -c "nmcli -t -f DEVICE,STATE dev | grep -q '^enp0s8:unmanaged'"
    check "automatic rollback cancelled" sh -c "! systemctl is-active -q yast-rollback.timer"
    ;;
  *)
    echo "usage: $0 start|nm|nm-check|ifupdown|none|finish" >&2; exit 1 ;;
esac
exit $FAILED
