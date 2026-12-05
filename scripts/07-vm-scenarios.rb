# Étape 6 — scénarios de test du backend ifupdown sur la VM Debian 12.
#
# Utilise le code de YaST sans interface (lecteur, écrivain, PackageSystem),
# applique réellement la configuration (ifdown/ifup) sur la carte de test
# enp0s8 et vérifie le fichier écrit, l'état du système et la relecture.
# enp0s3 (accès SSH) n'est jamais modifiée.
#
#   Y2DIR=/root/yast-network-src/src ruby 07-vm-scenarios.rb <scénario>
#
# Scénarios : route unroute vlan unvlan bridge unbridge bond unbond lacp lacp2 lacp2-check lacp2-failover
#   unlacp2 ethtool ethtool-check unethtool virtual virtual-check unvirtual dhcp dhcp-live
#   dhcp-check forwarding unforwarding ipv6gw unipv6gw hosts module unmodule ipv6off ipv6on
#   rename rename-check unrename mtu mtu-check unmtu alias alias-check unalias bondadd bondadd-check bonddel undummy
#   static status
require "yast"
require "y2network/config"
require "y2network/config_writer"
require "y2network/backends"
require "y2network/route"
require "y2network/startmode"
require "y2network/boot_protocol"
require "y2network/ip_address"
require "y2network/virtual_interface"
require "y2network/connection_config/ip_config"
require "y2network/connection_config/vlan"
require "y2network/connection_config/ethernet"
require "y2network/connection_config/dummy"
require "y2network/connection_config/tap"
require "y2network/connection_config/bridge"
require "y2network/connection_config/bonding"
require "y2network/driver"

Yast.import "Lan"
Yast.import "PackageSystem"

TEST = "enp0s8".freeze
D = "/etc/network/interfaces.d".freeze
$failed = false

def check(condition, label)
  puts "#{condition ? "PASS" : "FAIL"}  #{label}"
  $failed ||= !condition
end

def sh(cmd)
  `#{cmd} 2>&1`
end

def read_config
  Y2Network::Config.from(:ifupdown).config
end

# The interface is UP (not only holding the address) with the address.
# The VirtualBox e1000 card needs about 2 s to get its link back after ifup.
def up_with?(iface, address, timeout: 10)
  timeout.times do
    line = sh("ip -br a show #{iface}")
    return true if line.split[1] == "UP" && line.include?(address)

    sleep 1
  end
  false
end

# An address of the DHCP range 192.168.50.100-199 on the test interface
def dhcp_address?
  sh("ip -4 -br a show #{TEST}") =~ %r{192\.168\.50\.1\d\d/24}
end

def dhclient_running?
  sh("pgrep -af dhclient").lines.any? { |l| l.include?(TEST) }
end

# Ping through the network, retried: LACP and ARP need a few seconds to converge
def ping_ok?(address, timeout: 10)
  timeout.times do
    return true if sh("ping -c 1 -W 1 #{address}").include?(" 0% packet loss")
  end
  false
end

def static_ip(str)
  Y2Network::ConnectionConfig::IPConfig.new(Y2Network::IPAddress.from_string(str))
end

def startmode(name)
  Y2Network::Startmode.create(name)
end

# Writes cfg (changes from old) and applies it, installing the Debian
# packages the connection types need, as the "packages" step of yast2 lan does
def write(old, cfg, apply: true)
  backend = Y2Network::Backends::Ifupdown.new
  missing = backend.packages_for(cfg).reject { |p| Yast::PackageSystem.Installed(p) }
  unless missing.empty?
    ok = Yast::PackageSystem.DoInstall(missing)
    check(ok && missing.all? { |p| Yast::PackageSystem.Installed(p) },
      "PackageSystem.DoInstall #{missing.join(" ")} (apt-get)")
  end
  Yast::Lan.write_only = !apply
  result = Y2Network::ConfigWriter.for(:ifupdown).write(cfg, old)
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

def set_static(conn, ip)
  conn.bootproto = Y2Network::BootProtocol::STATIC
  conn.ip = static_ip(ip)
  conn.startmode = startmode("auto")
end

def set_port(conn)
  conn.bootproto = Y2Network::BootProtocol::NONE
  conn.ip = nil
  conn.ip_aliases = []
  conn.startmode = startmode("hotplug")
end

def show(path)
  puts "      --- #{path}"
  puts(File.exist?(path) ? File.read(path).gsub(/^/, "      ") : "      (absent)")
end

scenario = ARGV.first
case scenario
when "route"
  change do |cfg|
    cfg.routing.tables.first.routes << Y2Network::Route.new(
      to: IPAddr.new("10.20.0.0/16"), gateway: IPAddr.new("192.168.50.254"),
      interface: cfg.interfaces.by_name(TEST)
    )
  end
  show("#{D}/#{TEST}")
  check(File.read("#{D}/#{TEST}").include?("up ip route add 10.20.0.0/16 via 192.168.50.254"), "route in the file")
  check(sh("ip route").include?("10.20.0.0/16 via 192.168.50.254 dev #{TEST}"), "route active")
  check(read_config.routing.routes.any? { |r| r.to == IPAddr.new("10.20.0.0/16") }, "route read back")

when "unroute"
  change do |cfg|
    cfg.routing.tables.first.routes.reject! { |r| r.to == IPAddr.new("10.20.0.0/16") }
  end
  check(!File.read("#{D}/#{TEST}").include?("10.20.0.0"), "route removed from the file")
  check(!sh("ip route").include?("10.20.0.0/16"), "route no longer active")

when "vlan"
  change do |cfg|
    vlan = Y2Network::ConnectionConfig::Vlan.new
    vlan.name = vlan.interface = "#{TEST}.100"
    vlan.parent_device = TEST
    vlan.vlan_id = 100
    set_static(vlan, "192.168.100.1/24")
    add_connection(cfg, vlan)
  end
  show("#{D}/#{TEST}_100")
  check(sh("ip -br a show #{TEST}.100").include?("192.168.100.1/24"), "VLAN #{TEST}.100 up with 192.168.100.1/24")
  check(sh("ip -d link show #{TEST}.100").include?("vlan protocol 802.1Q id 100"), "802.1Q id 100 on #{TEST}")
  conn = read_config.connections.by_name("#{TEST}.100")
  check(conn && conn.vlan_id == 100 && conn.parent_device == TEST, "VLAN read back")

when "unvlan"
  change { |cfg| cfg.connections.reject! { |c| c.name == "#{TEST}.100" } }
  check(!File.exist?("#{D}/#{TEST}_100"), "VLAN file removed")
  check(!sh("ip link").include?("#{TEST}.100"), "VLAN link deleted")

when "bridge"
  change do |cfg|
    set_port(cfg.connections.by_name(TEST))
    br = Y2Network::ConnectionConfig::Bridge.new
    br.name = br.interface = "br0"
    br.ports = [TEST]
    br.stp = false
    br.forward_delay = 0
    set_static(br, "192.168.50.1/24")
    add_connection(cfg, br)
  end
  show("#{D}/#{TEST}")
  show("#{D}/br0")
  check(sh("ip -br a show br0").include?("192.168.50.1/24"), "br0 up with 192.168.50.1/24")
  check(sh("ip link show #{TEST}").include?("master br0"), "#{TEST} enslaved to br0")
  check(!sh("ip -br a show #{TEST}").include?("192.168.50.1"), "address moved off #{TEST}")
  conn = read_config.connections.by_name("br0")
  check(conn && conn.ports == [TEST], "bridge read back")

when "unbridge"
  change do |cfg|
    cfg.connections.reject! { |c| c.name == "br0" }
    set_static(cfg.connections.by_name(TEST), "192.168.50.1/24")
  end
  show("#{D}/#{TEST}")
  check(!sh("ip link").include?("br0"), "br0 deleted")
  check(!File.exist?("#{D}/br0"), "br0 file removed")
  check(up_with?(TEST, "192.168.50.1/24"), "#{TEST} UP again with 192.168.50.1/24")

when "bond"
  change do |cfg|
    set_port(cfg.connections.by_name(TEST))
    bond = Y2Network::ConnectionConfig::Bonding.new
    bond.name = bond.interface = "bond0"
    bond.ports = [TEST]
    bond.options = "mode=active-backup miimon=100"
    set_static(bond, "192.168.60.1/24")
    add_connection(cfg, bond)
  end
  show("#{D}/bond0")
  check(sh("ip -br a show bond0").include?("192.168.60.1/24"), "bond0 up with 192.168.60.1/24")
  bonding = sh("cat /proc/net/bonding/bond0")
  check(bonding.include?("Slave Interface: #{TEST}"), "#{TEST} is a port of bond0")
  check(bonding.include?("active-backup"), "mode active-backup")
  conn = read_config.connections.by_name("bond0")
  check(conn && conn.ports == [TEST] && conn.options.include?("mode=active-backup"), "bond read back")

when "lacp"
  # 802.3ad with the usual options; one port only, and no LACP partner on
  # the VirtualBox internal network: the negotiation itself is not tested
  options = "mode=802.3ad miimon=100 lacp_rate=fast xmit_hash_policy=layer3+4"
  change do |cfg|
    set_port(cfg.connections.by_name(TEST))
    bond = Y2Network::ConnectionConfig::Bonding.new
    bond.name = bond.interface = "bond0"
    bond.ports = [TEST]
    bond.options = options
    set_static(bond, "192.168.60.1/24")
    add_connection(cfg, bond)
  end
  show("#{D}/bond0")
  bonding = sh("cat /proc/net/bonding/bond0")
  check(bonding.include?("Bonding Mode: IEEE 802.3ad Dynamic link aggregation"), "mode 802.3ad active")
  check(bonding.include?("LACP rate: fast"), "LACP rate fast")
  check(bonding.include?("Transmit Hash Policy: layer3+4"), "xmit hash policy layer3+4")
  check(bonding.include?("MII Polling Interval (ms): 100"), "miimon 100")
  check(bonding.include?("Slave Interface: #{TEST}"), "#{TEST} is a port of bond0")
  check(up_with?("bond0", "192.168.60.1/24"), "bond0 UP with 192.168.60.1/24")
  conn = read_config.connections.by_name("bond0")
  check(conn && conn.options.split.sort == options.split.sort, "LACP options read back")
  puts bonding.lines.grep(/Partner Mac|Aggregator ID|Actor Key/).map { |l| "      #{l}" }.join

when "lacp2", "lacp2-check"
  # real 802.3ad negotiation with two ports, against the partner of
  # 08-lacp-partner.sh (bondp 192.168.70.2 in the "lacppeer" namespace)
  ports = ["enp0s9", "enp0s10"]
  options = "mode=802.3ad miimon=100 lacp_rate=fast xmit_hash_policy=layer3+4"
  if scenario == "lacp2"
    change do |cfg|
      ports.each do |name|
        port = cfg.connections.by_name(name)
        unless port
          port = Y2Network::ConnectionConfig::Ethernet.new
          port.name = port.interface = name
          cfg.connections << port
        end
        set_port(port) # as the YaST bond dialog does: no address, hotplug
      end
      bond = Y2Network::ConnectionConfig::Bonding.new
      bond.name = bond.interface = "bond1"
      bond.ports = ports
      bond.options = options
      set_static(bond, "192.168.70.1/24")
      add_connection(cfg, bond)
    end
    ports.each { |p| show("#{D}/#{p}") }
    show("#{D}/bond1")
  end
  # VirtualBox internal networks only deliver frames to the original MAC of
  # a card: the second port of a bond (which uses the MAC of the first one)
  # would not receive anything. A real switch learns MACs. Test setup only.
  ports.each { |p| sh("ip link set #{p} promisc on") }
  check(up_with?("bond1", "192.168.70.1/24", timeout: 30), "bond1 UP with 192.168.70.1/24")
  # LACP needs a few seconds to converge
  bonding = ""
  20.times do
    bonding = sh("cat /proc/net/bonding/bond1")
    break if bonding.scan(/Partner Mac Address: (\S+)/).flatten.count { |m| m != "00:00:00:00:00:00" } >= 1

    sleep 1
  end
  check(bonding.include?("IEEE 802.3ad Dynamic link aggregation"), "mode 802.3ad")
  ports.each { |p| check(bonding.include?("Slave Interface: #{p}"), "#{p} is a port of bond1") }
  partner = bonding[/Active Aggregator Info:.*?Partner Mac Address: (\S+)/m, 1]
  check(partner && partner != "00:00:00:00:00:00", "LACP partner seen (#{partner})")
  aggregators = bonding.scan(/Slave Interface: \S+.*?Aggregator ID: (\d+)/m).flatten.uniq
  check(aggregators.size == 1, "both ports in the same aggregator (#{aggregators.join(",")})")
  check(ping_ok?("192.168.70.2"), "ping 192.168.70.2 through the bond")
  nm = sh("nmcli -t -f DEVICE,STATE dev")
  ports.each do |p|
    state = nm[/^#{p}:(.*)$/, 1]
    check(state.nil? || state.start_with?("unmanaged"), "NetworkManager leaves #{p} alone (#{state})")
  end

when "lacp2-failover"
  sh("ip link set enp0s9 down")
  sleep 3
  check(ping_ok?("192.168.70.2"), "ping still OK with enp0s9 down")
  sh("ip link set enp0s9 up")
  sleep 5
  check(sh("cat /proc/net/bonding/bond1").scan(/MII Status: up/).size == 3, "enp0s9 back in bond1")

when "unlacp2"
  change do |cfg|
    cfg.connections.reject! { |c| ["bond1", "enp0s9", "enp0s10"].include?(c.name) }
  end
  check(!sh("ip link").include?("bond1:"), "bond1 deleted")
  check(!File.exist?("#{D}/bond1"), "bond1 file removed")

when "ethtool", "ethtool-check"
  # "Ethtool Options" of the Hardware tab, both SUSE forms (-K ... and -s settings)
  options = "-K iface tso off gro off; speed 100 duplex full autoneg off"
  if scenario == "ethtool"
    change { |cfg| cfg.connections.by_name(TEST).ethtool_options = options }
    show("#{D}/#{TEST}")
    check(File.read("#{D}/#{TEST}").include?("pre-up /usr/sbin/ethtool -K #{TEST} tso off gro off"),
      "pre-up ethtool -K written")
    check(File.read("#{D}/#{TEST}").include?("pre-up /usr/sbin/ethtool -s #{TEST} speed 100 duplex full autoneg off"),
      "pre-up ethtool -s written")
  end
  check(Yast::PackageSystem.Installed("ethtool"), "ethtool package installed")
  features = sh("ethtool -k #{TEST}")
  check(features.include?("tcp-segmentation-offload: off"), "TSO off")
  check(features.include?("generic-receive-offload: off"), "GRO off")
  link = sh("ethtool #{TEST}")
  # the VirtualBox e1000 always reports 1000 Mb/s: the "-s" command is
  # checked through the auto-negotiation it turns off
  check(link.include?("Auto-negotiation: off"), "ethtool -s applied (auto-negotiation off)")
  check(read_config.connections.by_name(TEST).ethtool_options == options.sub("iface", TEST),
    "ethtool options read back")
  check(up_with?(TEST, "192.168.50.1/24"), "#{TEST} UP with 192.168.50.1/24")

when "unethtool"
  change { |cfg| cfg.connections.by_name(TEST).ethtool_options = "" }
  show("#{D}/#{TEST}")
  check(!File.read("#{D}/#{TEST}").include?("ethtool"), "pre-up ethtool lines removed")
  # the driver keeps its settings until it is reset: back to the defaults (test cleanup)
  sh("ethtool -K #{TEST} tso on gro on; ethtool -s #{TEST} autoneg on")
  check(up_with?(TEST, "192.168.50.1/24"), "#{TEST} UP with 192.168.50.1/24")

when "virtual", "virtual-check"
  # dummy and TAP interfaces: ifupdown has to create them (pre-up commands)
  if scenario == "virtual"
    change do |cfg|
      dummy = Y2Network::ConnectionConfig::Dummy.new
      dummy.name = dummy.interface = "dummy0"
      set_static(dummy, "10.99.0.1/32")
      add_connection(cfg, dummy)
      tap = Y2Network::ConnectionConfig::Tap.new
      tap.name = tap.interface = "tap0"
      tap.bootproto = Y2Network::BootProtocol::NONE
      tap.startmode = startmode("auto")
      tap.owner = "nobody"
      tap.group = "nogroup"
      add_connection(cfg, tap)
    end
    show("#{D}/dummy0")
    show("#{D}/tap0")
  end
  check(sh("ip -d link show dummy0").include?("dummy "), "dummy0 exists (type dummy)")
  check(sh("ip -br a show dummy0").include?("10.99.0.1/32"), "dummy0 has 10.99.0.1/32")
  check(sh("ip -d link show tap0").include?("tun type tap"), "tap0 exists (type tap)")
  check(File.read("/sys/class/net/tap0/owner").strip == "65534" &&
        File.read("/sys/class/net/tap0/group").strip == "65534", "tap0 owned by nobody:nogroup")
  conns = read_config.connections
  check(conns.by_name("dummy0").is_a?(Y2Network::ConnectionConfig::Dummy), "dummy0 read back as dummy")
  tap = conns.by_name("tap0")
  check(tap.is_a?(Y2Network::ConnectionConfig::Tap) && tap.owner == "nobody" && tap.group == "nogroup",
    "tap0 read back as TAP nobody:nogroup")

when "unvirtual"
  change { |cfg| cfg.connections.reject! { |c| ["dummy0", "tap0"].include?(c.name) } }
  check(!sh("ip link").include?("dummy0"), "dummy0 deleted")
  check(!sh("ip link").include?("tap0"), "tap0 deleted")
  check(!File.exist?("#{D}/dummy0") && !File.exist?("#{D}/tap0"), "files removed")

when "forwarding", "unforwarding"
  on = scenario == "forwarding"
  change do |cfg|
    cfg.routing.forward_ipv4 = on
    cfg.routing.forward_ipv6 = on
  end
  value = on ? "1" : "0"
  check(sh("sysctl -n net.ipv4.ip_forward").strip == value, "net.ipv4.ip_forward = #{value}")
  check(sh("sysctl -n net.ipv6.conf.all.forwarding").strip == value, "net.ipv6.conf.all.forwarding = #{value}")
  check(sh("cat /etc/sysctl.d/70-yast.conf") =~ /net.ipv4.ip_forward\s*=\s*#{value}/, "kept in /etc/sysctl.d/70-yast.conf")
  check(read_config.routing.forward_ipv4 == on, "forwarding read back")

when "ipv6gw"
  change do |cfg|
    conn = cfg.connections.by_name(TEST)
    conn.ip_aliases = [Y2Network::ConnectionConfig::IPConfig.new(Y2Network::IPAddress.from_string("2001:db8:50::1/64"))]
    cfg.routing.tables.first.routes << Y2Network::Route.new(
      to: :default, gateway: IPAddr.new("2001:db8:50::fe"), interface: cfg.interfaces.by_name(TEST)
    )
  end
  show("#{D}/#{TEST}")
  check(File.read("#{D}/#{TEST}") =~ /iface #{TEST} inet6 static\n\s+address 2001:db8:50::1\/64\n\s+gateway 2001:db8:50::fe/,
    "inet6 stanza with gateway")
  check(sh("ip -6 route show default").include?("via 2001:db8:50::fe dev #{TEST}"), "IPv6 default route active")
  check(read_config.routing.routes.any? { |r| r.default? && r.gateway == IPAddr.new("2001:db8:50::fe") },
    "IPv6 gateway read back")

when "unipv6gw"
  change do |cfg|
    cfg.connections.by_name(TEST).ip_aliases = []
    cfg.routing.tables.first.routes.reject! { |r| r.default? && r.gateway&.ipv6? }
  end
  check(!File.read("#{D}/#{TEST}").include?("inet6"), "inet6 stanza removed")
  check(!sh("ip -6 route show default").include?("2001:db8:50::fe"), "IPv6 default route removed")

when "hosts"
  change { |cfg| cfg.connections.by_name(TEST).hostnames = ["yast-test-host"] }
  check(sh("cat /etc/hosts") =~ /^192\.168\.50\.1\s+yast-test-host/, "/etc/hosts: 192.168.50.1 yast-test-host")

when "module", "unmodule"
  params = (scenario == "module") ? "TxDescriptors=256" : ""
  change { |cfg| cfg.drivers = [Y2Network::Driver.new("e1000", params)] }
  conf = sh("cat /etc/modprobe.d/50-yast.conf 2>/dev/null")
  if scenario == "module"
    check(conf.include?("options e1000 TxDescriptors=256"), "/etc/modprobe.d/50-yast.conf: options e1000")
    check(sh("modprobe -c").include?("options e1000 TxDescriptors=256"), "seen by modprobe")
  else
    check(!conf.include?("TxDescriptors"), "e1000 options removed")
  end

when "ipv6off", "ipv6on"
  on = scenario == "ipv6on"
  Yast.import "Lan"
  Yast::Lan.SetIPv6(on)
  Yast::Lan.send(:writeIPv6)
  value = on ? "0" : "1"
  check(sh("sysctl -n net.ipv6.conf.all.disable_ipv6").strip == value, "net.ipv6.conf.all.disable_ipv6 = #{value}")
  check(!File.exist?("/etc/sysconfig/windowmanager"), "no SUSE /etc/sysconfig/windowmanager")

when "rename"
  change do |cfg|
    cfg.interfaces.by_name(TEST).rename("yt0", :mac)
    conn = cfg.connections.by_name(TEST)
    conn.name = conn.interface = "yt0"
  end
  show("/etc/udev/rules.d/70-persistent-net.rules")
  show("#{D}/yt0")
  check(sh("cat /etc/udev/rules.d/70-persistent-net.rules") =~ /ATTR\{address\}=="08:00:27:e7:30:46".*NAME="yt0"/i,
    "udev rule: MAC 08:00:27:e7:30:46 -> yt0")
  check(File.exist?("#{D}/yt0") && !File.exist?("#{D}/#{TEST}"), "stanza renamed to yt0")

when "rename-check"
  check(up_with?("yt0", "192.168.50.1/24", timeout: 30), "after reboot: yt0 UP with 192.168.50.1/24")
  check(!sh("ip link").include?("#{TEST}:"), "no #{TEST} any more")
  check(read_config.connections.by_name("yt0"), "yt0 read back")

when "unrename"
  change do |cfg|
    cfg.interfaces.by_name("yt0").rename(TEST, :mac)
    conn = cfg.connections.by_name("yt0")
    conn.name = conn.interface = TEST
  end
  check(sh("cat /etc/udev/rules.d/70-persistent-net.rules") =~ /NAME="#{TEST}"/, "udev rule back to #{TEST}")
  check(File.exist?("#{D}/#{TEST}") && !File.exist?("#{D}/yt0"), "stanza renamed back")

when "unbond"
  change do |cfg|
    cfg.connections.reject! { |c| c.name == "bond0" }
    set_static(cfg.connections.by_name(TEST), "192.168.50.1/24")
  end
  check(!sh("cat /proc/net/bonding/bond0").include?("Slave Interface"), "bond0 has no port any more")
  check(!File.exist?("#{D}/bond0"), "bond0 file removed")
  check(up_with?(TEST, "192.168.50.1/24"), "#{TEST} UP again with 192.168.50.1/24")

when "dhcp"
  # file only: there is no DHCP server on the internal network (dhclient would wait 60 s)
  old = read_config
  cfg = old.copy
  conn = cfg.connections.by_name(TEST)
  conn.bootproto = Y2Network::BootProtocol::DHCP4
  conn.ip = nil
  write(old, cfg, apply: false)
  show("#{D}/#{TEST}")
  check(File.read("#{D}/#{TEST}").include?("iface #{TEST} inet dhcp"), "inet dhcp written")
  check(read_config.connections.by_name(TEST).bootproto == Y2Network::BootProtocol::DHCP4, "dhcp4 read back")

when "dhcp-live"
  # needs the VirtualBox DHCP server of the "yasttest" network (192.168.50.100-199)
  resolv_before = File.read("/etc/resolv.conf")
  change do |cfg|
    conn = cfg.connections.by_name(TEST)
    conn.bootproto = Y2Network::BootProtocol::DHCP4
    conn.ip = nil
  end
  show("#{D}/#{TEST}")
  check(File.read("#{D}/#{TEST}").include?("iface #{TEST} inet dhcp"), "inet dhcp written")
  check(up_with?(TEST, "192.168.50.1", timeout: 30) && dhcp_address?, "lease 192.168.50.100-199 obtained")
  check(dhclient_running?, "dhclient running for #{TEST}")
  check(read_config.connections.by_name(TEST).bootproto == Y2Network::BootProtocol::DHCP4, "dhcp4 read back")
  puts "      resolv.conf changed by dhclient:\n#{File.read("/etc/resolv.conf").gsub(/^/, "        ")}" \
    if File.read("/etc/resolv.conf") != resolv_before
  check(!sh("getent ahosts deb.debian.org").empty?, "DNS still resolves (deb.debian.org)")

when "dhcp-check"
  show("#{D}/#{TEST}")
  check(up_with?(TEST, "192.168.50.1", timeout: 30) && dhcp_address?, "lease 192.168.50.100-199 present")
  check(dhclient_running?, "dhclient running for #{TEST}")
  check(!sh("getent ahosts deb.debian.org").empty?, "DNS resolves (deb.debian.org)")

when "static"
  change { |cfg| set_static(cfg.connections.by_name(TEST), "192.168.50.1/24") }
  check(up_with?(TEST, "192.168.50.1/24"), "#{TEST} UP with 192.168.50.1/24")
  check(!dhcp_address?, "no DHCP address left on #{TEST}")
  check(!dhclient_running?, "no dhclient left for #{TEST} (lease released)")

when "mtu", "mtu-check"
  if scenario == "mtu"
    change { |cfg| cfg.connections.by_name(TEST).mtu = 1400 }
    show("#{D}/#{TEST}")
    check(File.read("#{D}/#{TEST}") =~ /^\s+mtu 1400$/, "mtu 1400 in the file")
  end
  check(sh("ip link show #{TEST}").include?(" mtu 1400 "), "#{TEST}: mtu 1400 active")
  check(up_with?(TEST, "192.168.50.1/24", timeout: 30), "#{TEST} UP with 192.168.50.1/24")
  check(read_config.connections.by_name(TEST).mtu == 1400, "mtu read back")

when "unmtu"
  change { |cfg| cfg.connections.by_name(TEST).mtu = nil }
  check(File.read("#{D}/#{TEST}") !~ /mtu/, "mtu removed from the file")
  check(sh("ip link show #{TEST}").include?(" mtu 1500 "), "#{TEST}: back to mtu 1500")
  check(up_with?(TEST, "192.168.50.1/24"), "#{TEST} UP with 192.168.50.1/24")

when "alias", "alias-check"
  if scenario == "alias"
    change do |cfg|
      ip = Y2Network::ConnectionConfig::IPConfig.new(
        Y2Network::IPAddress.from_string("192.168.51.1/24"), id: "_0", label: "1"
      )
      cfg.connections.by_name(TEST).ip_aliases = [ip]
    end
    show("#{D}/#{TEST}")
    check(File.read("#{D}/#{TEST}") =~ /^iface #{TEST}:1 inet static\n\s+address 192.168.51.1\/24/,
      "#{TEST}:1 stanza written")
  end
  check(sh("ip -4 a show #{TEST}") =~ /inet 192\.168\.51\.1\/24 .*#{TEST}:1/, "192.168.51.1/24 active, label #{TEST}:1")
  check(up_with?(TEST, "192.168.50.1/24", timeout: 30), "main address 192.168.50.1/24 kept")
  conn = read_config.connections.by_name(TEST)
  check(conn.ip_aliases.map { |i| [i.address.to_s, i.label] } == [["192.168.51.1/24", "1"]], "alias read back")

when "unalias"
  change { |cfg| cfg.connections.by_name(TEST).ip_aliases = [] }
  check(!File.read("#{D}/#{TEST}").include?("#{TEST}:1"), "#{TEST}:1 stanza removed")
  check(!sh("ip -4 a show #{TEST}").include?("192.168.51.1"), "192.168.51.1 no longer active")
  check(up_with?(TEST, "192.168.50.1/24"), "#{TEST} UP with 192.168.50.1/24")

when "bondadd", "bondadd-check"
  # needs the "bond" scenario first; a dummy interface is the second port
  if scenario == "bondadd"
    change do |cfg|
      dummy = Y2Network::ConnectionConfig::Dummy.new
      dummy.name = dummy.interface = "dm0"
      set_port(dummy)
      add_connection(cfg, dummy)
      cfg.connections.by_name("bond0").ports = [TEST, "dm0"]
    end
    show("#{D}/bond0")
    show("#{D}/dm0")
  end
  bonding = sh("cat /proc/net/bonding/bond0")
  check(bonding.include?("Slave Interface: #{TEST}") && bonding.include?("Slave Interface: dm0"),
    "bond0 ports: #{TEST} and dm0")
  check(up_with?("bond0", "192.168.60.1/24"), "bond0 UP with 192.168.60.1/24")
  check(read_config.connections.by_name("bond0").ports.sort == ["dm0", TEST].sort, "ports read back")

when "bonddel"
  change { |cfg| cfg.connections.by_name("bond0").ports = [TEST] }
  show("#{D}/bond0")
  show("#{D}/dm0")
  bonding = sh("cat /proc/net/bonding/bond0")
  check(bonding.include?("Slave Interface: #{TEST}") && !bonding.include?("Slave Interface: dm0"),
    "bond0 ports: #{TEST} only")
  check(!sh("ip link show dm0").include?("master bond0"), "dm0 released by bond0")
  check(!File.read("#{D}/dm0").include?("bond-master"), "no bond-master left on dm0")
  check(up_with?("bond0", "192.168.60.1/24"), "bond0 UP with 192.168.60.1/24")
  check(read_config.connections.by_name("bond0").ports == [TEST], "ports read back")

when "undummy"
  change { |cfg| cfg.connections.reject! { |c| c.name == "dm0" } }
  check(!sh("ip link").include?("dm0"), "dm0 deleted")

when "status"
  puts sh("ip -br a; ip route; ifquery --state")
  Dir.glob("#{D}/*").sort.each { |f| show(f) }

else
  abort "usage: #{$PROGRAM_NAME} route|unroute|vlan|unvlan|bridge|unbridge|bond|unbond|dhcp|dhcp-live|dhcp-check|lacp|lacp2|lacp2-check|lacp2-failover|unlacp2|ethtool|ethtool-check|unethtool|virtual|virtual-check|unvirtual|forwarding|unforwarding|ipv6gw|unipv6gw|hosts|module|unmodule|ipv6off|ipv6on|rename|rename-check|unrename|mtu|mtu-check|unmtu|alias|alias-check|unalias|bondadd|bondadd-check|bonddel|undummy|static|status"
end

check(sh("ip -br a show enp0s3").include?("10.0.2.15"), "enp0s3 (SSH access) untouched") unless scenario == "status"
exit($failed ? 1 : 0)
