#!/bin/bash
# End-to-end: YaST writes DHCP+Zeroconf on veth zc0 and hostname-from-DHCP for zc0
export Y2DIR=/root/yast-network-src/src LANG=C.UTF-8 TERM=dumb
ok() { if eval "$2" >/dev/null 2>&1; then echo "PASS  $1"; else echo "FAIL  $1"; fi; }
HOST0=$(hostname); cp -a /etc/hostname /root/hostname.before
ip netns add zcpeer; ip link add zc0 type veth peer name zc1 netns zcpeer; ip -n zcpeer link set zc1 up
yast_write() { ruby -e '
  require "yast"; require "y2network/config"; require "y2network/config_writer"
  require "y2network/connection_config/ethernet"; require "y2network/interface"
  Yast.import "Lan"
  old = Y2Network::Config.from(:ifupdown).config
  cfg = old.copy
  case ARGV[0]
  when "add"
    c = Y2Network::ConnectionConfig::Ethernet.new
    c.name = c.interface = "zc0"; c.startmode = Y2Network::Startmode.create("manual")
    c.bootproto = Y2Network::BootProtocol::DHCP_AUTOIP
    cfg.add_or_update_connection_config(c)
    cfg.hostname.dhcp_hostname = "zc0"
  when "del"
    cfg.delete_interface("zc0") rescue cfg.connections.delete_if { |c| c.name == "zc0" }
    cfg.hostname.dhcp_hostname = :none
  end
  Y2Network::ConfigWriter.for(:ifupdown).write(cfg, old, only: [:connections, :hostname])
  puts Y2Network::Config.from(:ifupdown).config.then { |n| [n.connections.by_name("zc0")&.bootproto&.name, n.hostname.dhcp_hostname].inspect }
' "$1"; }
echo "== YaST writes zc0 = DHCP+Zeroconf, hostname via DHCP on zc0"
yast_write add
cat /etc/network/interfaces.d/zc0 2>/dev/null || grep -A4 zc0 /etc/network/interfaces
ok "hook written" "grep -q 'YAST_DHCP_HOSTNAME=zc0' /etc/dhcp/dhclient-exit-hooks.d/yast-dhcp-hostname"
ifup zc0 >/tmp/ifup.log 2>&1; sleep 15
ok "no DHCP server: link-local address" "ip -4 a show zc0 | grep -q 'inet 169.254'"
ip -n zcpeer addr add 10.99.0.1/24 dev zc1
ip netns exec zcpeer dnsmasq --pid-file=/run/zc-dnsmasq.pid --interface=zc1 --bind-interfaces --dhcp-range=10.99.0.50,10.99.0.60,1h --port=0 --dhcp-leasefile=/tmp/zc.leases --dhcp-option-force=12,yast-dhcp-name
for i in $(seq 1 70); do ip -4 a show zc0 | grep -q 'inet 10.99' && break; sleep 5; done; sleep 5
ok "DHCP server appears: lease obtained" "ip -4 a show zc0 | grep -q 'inet 10.99'"
ok "link-local address released" "! ip -4 a show zc0 | grep -q 'inet 169.254'"
ok "hostname set from DHCP" "[ \"\$(hostname)\" = yast-dhcp-name ]"
echo "== YaST removes zc0 and the DHCP hostname"
ifdown zc0 >/dev/null 2>&1
yast_write del
ok "hook removed" "[ ! -e /etc/dhcp/dhclient-exit-hooks.d/yast-dhcp-hostname ]"
ok "static hostname back" "[ \"\$(hostname)\" = $HOST0 ]"
kill $(cat /run/zc-dnsmasq.pid); ip link del zc0; ip netns del zcpeer
hostname "$HOST0"; cp -a /root/hostname.before /etc/hostname
ok "enp0s3 (SSH access) untouched" "ip -4 a show enp0s3 | grep -q inet"
