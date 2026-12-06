# Scenarios of the NetworkManager backend (Debian): YaST reads and writes the
# NetworkManager profiles and applies them with nmcli.
#
# Only test interfaces (dummy, bridge, VLAN) and a Wi-Fi profile that is never
# activated are created; the profile of the access connection (SSH) is protected:
# its fingerprint and the gateway are checked after each scenario.
#
#   PROTECT=<SSH interface> GW=<gateway> ruby 17-nm-scenarios.rb <scenario>
#
# Scenarios: status noop dummy dummy-edit dummy-manual bridge vlan wifi dns undns
#            routes unroutes (after dummy) dhcp undhcp cleanup
#
# dhcp: veth pair eth9 <-> eth9p (namespace yastdhcp, dnsmasq 10.88.0.0/24); YaST's
# DHCP options are global: they also apply to the other DHCP connections
# (the Wi-Fi for example) until undhcp.
require "yast"
require "digest"
require "y2network/config"
require "y2network/config_writer"
require "y2network/startmode"
require "y2network/boot_protocol"
require "y2network/ip_address"
require "y2network/virtual_interface"
require "y2network/connection_config/ip_config"
require "y2network/connection_config/dummy"
require "y2network/connection_config/bridge"
require "y2network/connection_config/vlan"
require "y2network/connection_config/wireless"
require "y2network/connection_config/ethernet"
require "y2network/route"
require "y2network/network_manager/profiles"

Yast.import "Lan"
Yast.import "NetworkConfig"

PROTECT = ENV.fetch("PROTECT")
GW = ENV.fetch("GW")
NM_DIR = "/etc/NetworkManager/system-connections".freeze
WIFI = ENV.fetch("WIFI", "wlo1")
$failed = false

def check(condition, label)
  puts "#{condition ? "PASS" : "FAIL"}  #{label}"
  $failed ||= !condition
end

def sh(cmd)
  `#{cmd} 2>&1`
end

def read_config
  Y2Network::Config.from(:network_manager).config.tap { |c| c.backend = :network_manager }
end

def protected_profile
  Y2Network::NetworkManager::Profiles.new.by_interface[PROTECT]
end

def fingerprint
  path = protected_profile&.path
  path ? Digest::SHA256.file(path).hexdigest : "none"
end

def write(old, cfg)
  Yast::Lan.write_only = false
  result = Y2Network::ConfigWriter.for(:network_manager).write(cfg, old)
  result.issues.to_a.each { |i| puts "      issue: #{i.message}" }
end

def change
  old = read_config
  cfg = old.copy
  yield cfg
  write(old, cfg)
end

def add_connection(cfg, conn)
  cfg.connections << conn
  cfg.interfaces << Y2Network::VirtualInterface.from_connection(conn) unless cfg.interfaces.by_name(conn.name)
end

def static(conn, *ips)
  conn.bootproto = Y2Network::BootProtocol::STATIC
  configs = ips.each_with_index.map do |ip, i|
    Y2Network::ConnectionConfig::IPConfig.new(Y2Network::IPAddress.from_string(ip), id: i.zero? ? "" : "_#{i}")
  end
  conn.ip = configs.first
  conn.ip_aliases = configs.drop(1)
  conn.startmode = Y2Network::Startmode.create("auto")
end

def wait_for(timeout = 15)
  timeout.times do
    return true if yield

    sleep 1
  end
  false
end

def nm_state(name)
  sh("nmcli -t -f GENERAL.STATE device show #{name}")[/:(\d+)/, 1].to_i
end

def profile_text(name)
  path = Y2Network::NetworkManager::Profiles.new.by_interface[name]&.path
  path ? File.read(path) : ""
end

before = fingerprint
scenario = ARGV.first

case scenario
when "status"
  read_config.connections.each do |c|
    ips = ([c.ip] + c.ip_aliases).compact.map { |i| i.address.to_s }
    puts "#{c.name} #{c.type.short_name} #{c.bootproto.name} #{ips.inspect} #{c.startmode.name} #{c.description.inspect}"
  end
when "noop"
  snap = -> { Dir.glob("/etc/NetworkManager/**/*").select { |f| File.file?(f) }.to_h { |f| [f, File.read(f)] } }
  files = snap.call
  old = read_config
  write(old, old.copy)
  check(snap.call == files, "nothing written when nothing changed")
when "dummy"
  change do |cfg|
    dm = Y2Network::ConnectionConfig::Dummy.new
    dm.name = dm.interface = "dm0"
    static(dm, "10.77.0.1/24", "10.77.1.1/24")
    add_connection(cfg, dm)
  end
  check(File.stat("#{NM_DIR}/dm0.nmconnection").mode & 0o777 == 0o600, "profile dm0 written (0600)")
  check(wait_for { sh("ip -br a show dm0").include?("10.77.1.1/24") }, "dm0 up with 10.77.0.1/24 and 10.77.1.1/24")
  check(sh("ip -br a show dm0").include?("10.77.0.1/24"), "main address present")
  check(nm_state("dm0") == 100, "dm0 activated by NetworkManager")
  dm = read_config.connections.by_name("dm0")
  check(dm.is_a?(Y2Network::ConnectionConfig::Dummy) && dm.ip_aliases.size == 1, "dm0 read back (dummy, 1 alias)")
when "dummy-edit"
  change do |cfg|
    dm = cfg.connections.by_name("dm0")
    dm.mtu = 1400
    dm.ip_aliases = []
    dm.description = "Test YaST"
  end
  check(wait_for { sh("ip link show dm0").include?("mtu 1400") }, "dm0 MTU 1400")
  check(wait_for { !sh("ip -br a show dm0").include?("10.77.1.1") }, "alias removed")
  check(sh("nmcli -t -f NAME,DEVICE connection show --active").include?("Test YaST:dm0"), "profile renamed 'Test YaST'")
when "dummy-manual"
  change { |cfg| cfg.connections.by_name("dm0").startmode = Y2Network::Startmode.create("manual") }
  check(profile_text("dm0").include?("autoconnect=false"), "autoconnect=false")
  check(read_config.connections.by_name("dm0").startmode.name == "manual", "read back as manual")
when "bridge"
  # bridge br0 with a dummy port dm1
  change do |cfg|
    port = Y2Network::ConnectionConfig::Dummy.new
    port.name = port.interface = "dm1"
    port.bootproto = Y2Network::BootProtocol::NONE
    port.startmode = Y2Network::Startmode.create("auto")
    add_connection(cfg, port)
    br = Y2Network::ConnectionConfig::Bridge.new
    br.name = br.interface = "br0"
    static(br, "10.78.0.1/24")
    br.ports = ["dm1"]
    br.stp = false
    add_connection(cfg, br)
  end
  check(profile_text("dm1").include?("master=br0"), "dm1 profile: port of br0")
  check(wait_for { sh("ip -br a show br0").include?("10.78.0.1/24") }, "br0 up with 10.78.0.1/24")
  check(wait_for { sh("ip link show dm1").include?("master br0") }, "dm1 in br0")
  check(read_config.connections.by_name("br0").ports == ["dm1"], "br0 read back with port dm1")
when "vlan"
  change do |cfg|
    vlan = Y2Network::ConnectionConfig::Vlan.new
    vlan.name = vlan.interface = "dm0.20"
    vlan.parent_device = "dm0"
    vlan.vlan_id = 20
    static(vlan, "10.79.0.1/24")
    add_connection(cfg, vlan)
  end
  check(wait_for { sh("ip -br a show dm0.20").include?("10.79.0.1/24") }, "VLAN dm0.20 up")
  check(sh("ip -d link show dm0.20").include?("vlan protocol 802.1Q id 20"), "VLAN id 20 on dm0")
when "wifi"
  # profile only (never activated: no real network, fake key). A real Wi-Fi
  # connection of the card is never reused: it would be overwritten, then
  # deleted by cleanup (its key cannot be restored by the script).
  existing = read_config.connections.by_name(WIFI)
  if existing && existing.essid != "YaST-Test"
    puts "SKIP  #{WIFI} already has a real Wi-Fi connection (#{existing.essid.inspect}): left untouched"
    exit 0
  end
  change do |cfg|
    wifi = cfg.connections.by_name(WIFI) || Y2Network::ConnectionConfig::Wireless.new.tap do |w|
      w.name = w.interface = WIFI
      cfg.connections << w
    end
    wifi.bootproto = Y2Network::BootProtocol::DHCP
    wifi.startmode = Y2Network::Startmode.create("manual")
    wifi.essid = "YaST-Test"
    wifi.auth_mode = :psk
    wifi.wpa_psk = "test-only-psk-1234"
  end
  text = profile_text(WIFI)
  check(text.include?("ssid=YaST-Test") && text.include?("key-mgmt=wpa-psk"), "Wi-Fi profile written (WPA-PSK)")
  check(text.include?("autoconnect=false"), "not activated automatically")
  w = read_config.connections.by_name(WIFI)
  check(w.essid == "YaST-Test" && w.wpa_psk == "test-only-psk-1234", "read back (SSID, key)")
when "dns"
  old_dns = sh("cat /etc/resolv.conf")
  File.write("/root/nm-resolv.before", old_dns)
  change do |cfg|
    cfg.dns.nameservers = [IPAddr.new(GW), IPAddr.new("9.9.9.9")]
    cfg.dns.searchlist = ["yast.test"]
  end
  check(File.exist?("/etc/NetworkManager/conf.d/50-yast-dns.conf"), "global DNS file written")
  check(wait_for { sh("cat /etc/resolv.conf").include?("9.9.9.9") }, "resolv.conf has 9.9.9.9")
  check(sh("cat /etc/resolv.conf").include?("yast.test"), "resolv.conf has search yast.test")
when "undns"
  change do |cfg|
    cfg.dns.nameservers = []
    cfg.dns.searchlist = []
  end
  check(!File.exist?("/etc/NetworkManager/conf.d/50-yast-dns.conf"), "global DNS file removed")
  check(wait_for { !sh("cat /etc/resolv.conf").include?("9.9.9.9") }, "resolv.conf back to the DHCP / profile servers")
when "routes"
  change do |cfg|
    routes = cfg.routing.tables.first.routes
    dm0 = cfg.interfaces.by_name("dm0")
    routes << Y2Network::Route.new(to: IPAddr.new("10.200.0.0/16"), gateway: IPAddr.new("10.77.0.254"),
      interface: dm0, options: "metric 50")
    # without interface: goes through the connection of the network of its gateway
    routes << Y2Network::Route.new(to: IPAddr.new("10.201.0.0/16"), gateway: IPAddr.new("10.77.0.253"))
    # without gateway: on the link
    routes << Y2Network::Route.new(to: IPAddr.new("10.202.0.0/16"), interface: dm0)
  end
  text = profile_text("dm0")
  check(text.match?(%r{^route\d+=10\.200\.0\.0/16,10\.77\.0\.254,50$}), "route with gateway and metric in the profile")
  check(text.match?(%r{^route\d+=10\.201\.0\.0/16,10\.77\.0\.253$}), "route without interface attached to dm0")
  check(text.match?(%r{^route\d+=10\.202\.0\.0/16$}), "route on the link")
  check(wait_for { sh("ip route show 10.200.0.0/16").include?("via 10.77.0.254 dev dm0") }, "10.200.0.0/16 via 10.77.0.254 applied")
  check(sh("ip route show 10.200.0.0/16").include?("metric 50"), "metric 50 applied")
  check(sh("ip route show 10.201.0.0/16").include?("via 10.77.0.253 dev dm0"), "10.201.0.0/16 applied")
  check(sh("ip route show 10.202.0.0/16").include?("dev dm0"), "10.202.0.0/16 on the link applied")
  back = read_config.routing.routes.select { |r| r.interface&.name == "dm0" }.map { |r| r.to.to_s }.sort
  check(back == ["10.200.0.0", "10.201.0.0", "10.202.0.0"], "3 routes of dm0 read back")
  check(sh("ip route show default").include?("via #{GW}"), "default route kept")
when "unroutes"
  change do |cfg|
    cfg.routing.tables.first.routes.reject! { |r| r.to.to_s == "10.200.0.0" }
  end
  text = profile_text("dm0")
  check(!text.include?("10.200.0.0") && text.scan(/^route(\d+)=/).flatten.sort == ["1", "2"], "route removed, others renumbered")
  check(wait_for { sh("ip route show 10.200.0.0/16").strip.empty? }, "10.200.0.0/16 removed from the kernel")
  check(sh("ip route show 10.201.0.0/16").include?("dev dm0"), "other routes kept")
when "dhcp"
  sh("ip netns add yastdhcp")
  sh("ip link add eth9 type veth peer name eth9p")
  sh("ip link set eth9p netns yastdhcp")
  sh("ip -n yastdhcp addr add 10.88.0.1/24 dev eth9p")
  sh("ip -n yastdhcp link set eth9p up")
  sh("rm -f /root/yast-dhcp.log")
  sh("ip netns exec yastdhcp dnsmasq --interface=eth9p --bind-interfaces --port=0 "      "--dhcp-range=10.88.0.50,10.88.0.60,1h --dhcp-option=3,10.88.0.1 --log-dhcp "      "--log-facility=/root/yast-dhcp.log --pid-file=/run/yast-dhcp.pid --dhcp-leasefile=/run/yast-dhcp.leases")
  Yast::NetworkConfig.Read
  File.write("/root/yast-dhcp-before.json", Yast::NetworkConfig.DHCP.to_a.inspect)
  Yast::NetworkConfig.DHCP["DHCLIENT_CLIENT_ID"] = "yast-test-id"
  Yast::NetworkConfig.DHCP["DHCLIENT_HOSTNAME_OPTION"] = "yast-dhcp-host"
  Yast::NetworkConfig.DHCP["DHCLIENT_SET_DEFAULT_ROUTE"] = false
  Yast::NetworkConfig.Write
  change do |cfg|
    eth = Y2Network::ConnectionConfig::Ethernet.new
    eth.name = eth.interface = "eth9"
    eth.bootproto = Y2Network::BootProtocol::DHCP4
    eth.startmode = Y2Network::Startmode.create("auto")
    add_connection(cfg, eth)
  end
  text = profile_text("eth9")
  check(text.include?("dhcp-client-id=yast-test-id") && text.include?("dhcp-hostname=yast-dhcp-host") &&
    text.include?("never-default=true"), "DHCP options in the profile of eth9")
  check(wait_for(30) { sh("ip -br -4 a show eth9").include?("10.88.0.5") }, "eth9 got an address from dnsmasq")
  log = File.exist?("/root/yast-dhcp.log") ? File.read("/root/yast-dhcp.log") : ""
  check(log.match?(/client provides name: yast-dhcp-host/), "host name yast-dhcp-host sent")
  leases = File.exist?("/run/yast-dhcp.leases") ? File.read("/run/yast-dhcp.leases") : ""
  # type 0 + "yast-test-id"
  check(leases.include?("00:79:61:73:74:2d:74:65:73:74:2d:69:64"), "client id yast-test-id sent")
  check(log.include?("option:  3 router  10.88.0.1"), "router offered by the server")
  check(!sh("ip route show default").include?("eth9"), "no default route through eth9 (never-default)")
  dhcp_profiles = Y2Network::NetworkManager::Profiles.new.by_interface.select do |_, pr|
    ["auto"].include?(pr.keyfile.get("ipv4", "method").to_s) || pr.keyfile.get("ipv4", "method").nil?
  end
  puts "      DHCP profiles updated: #{dhcp_profiles.keys.join(" ")}"
when "undhcp"
  change { |cfg| cfg.connections.reject! { |c| c.name == "eth9" } }
  check(Dir.glob("#{NM_DIR}/eth9.nmconnection").empty?, "profile of eth9 removed")
  Yast::NetworkConfig.Read
  Yast::NetworkConfig.DHCP["DHCLIENT_CLIENT_ID"] = ""
  Yast::NetworkConfig.DHCP["DHCLIENT_HOSTNAME_OPTION"] = "AUTO"
  Yast::NetworkConfig.DHCP["DHCLIENT_SET_DEFAULT_ROUTE"] = true
  Yast::NetworkConfig.Write
  change { |_cfg| }
  leftovers = Dir.glob("#{NM_DIR}/*").select { |f| File.read(f).match?(/dhcp-client-id|dhcp-hostname|never-default/) }
  check(leftovers.empty?, "DHCP options removed from all the profiles")
  sh("kill $(cat /run/yast-dhcp.pid)")
  sh("ip link del eth9")
  sh("ip netns del yastdhcp")
  check(!sh("ip link").include?("eth9"), "veth pair removed")
when "cleanup"
  change do |cfg|
    cfg.connections.reject! { |c| ["dm0", "dm1", "br0", "dm0.20"].include?(c.name) }
    cfg.connections.reject! { |c| c.name == WIFI && c.respond_to?(:essid) && c.essid == "YaST-Test" }
  end
  check(wait_for { !sh("ip link").match?(/ (dm0|dm1|br0)[:@]/) }, "test devices removed")
  leftover = Dir.glob("#{NM_DIR}/{dm0,dm1,br0,dm0.20,eth9}.nmconnection")
  # the Wi-Fi profile is a test one only with the test network name
  leftover += Dir.glob("#{NM_DIR}/#{WIFI}.nmconnection").select { |f| File.read(f).include?("ssid=YaST-Test") }
  check(leftover.empty?, "test profiles removed")
else
  abort "usage: #{$PROGRAM_NAME} status|noop|dummy|dummy-edit|dummy-manual|bridge|vlan|wifi|dns|undns|routes|unroutes|dhcp|undhcp|cleanup"
end

check(fingerprint == before, "profile of #{PROTECT} untouched")
check(sh("ping -c 1 -W 2 #{GW}").include?(" 0% packet loss"), "gateway #{GW} still reachable")
exit($failed ? 1 : 0)
