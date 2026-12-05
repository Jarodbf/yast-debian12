# Start mode as in "yast2 lan" (General tab: "Activate Device" + "Ifplugd
# Priority"): interface dialog (InterfaceConfigBuilder#save), "packages" step
# (Lan.Packages), then Lan.Write.
# Usage: ruby 16-startmode.rb <iface> <auto|hotplug|ifplugd|manual> [priority]
require "yast"
require "y2network/interface_config_builder"
Yast.import "Lan"
Yast.import "Package"
iface, mode, prio = ARGV
Yast::Lan.Read(:cache)
conn = Yast::Lan.yast_config.connections.by_name(iface)
conn = Marshal.load(Marshal.dump(conn)) # deep copy, as the edit dialog
builder = Y2Network::InterfaceConfigBuilder.for(conn.type, config: conn)
puts "#{iface}: startmode before: #{builder.startmode.name} (priority #{builder.ifplugd_priority})"
builder.startmode = mode
builder.ifplugd_priority = prio.to_i if mode == "ifplugd"
builder.save
pkgs = Yast::Lan.Packages
puts "packages to install: #{pkgs.inspect}"
# no confirmation popup here (InstallAll asks it in yast2 lan)
puts "install: #{Yast::Package.DoInstall(pkgs)}" unless pkgs.empty?
puts "Lan.Write: #{Yast::Lan.Write(gui: false)}"
