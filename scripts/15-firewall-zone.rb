# Firewall zone as in "yast2 lan": interface dialog (InterfaceConfigBuilder#save),
# "packages" step (Lan.Packages + Package.InstallAll), then Lan.Write.
# Usage: ruby 15-firewall-zone.rb <iface> <zone|"">
require "yast"
require "y2network/interface_config_builder"
Yast.import "Lan"
Yast.import "Package"
iface, zone = ARGV
Yast::Lan.Read(:cache)
conn = Yast::Lan.yast_config.connections.by_name(iface).dup
builder = Y2Network::InterfaceConfigBuilder.for(conn.type, config: conn)
puts "firewalld installed: #{Y2Firewall::Firewalld.instance.installed?}, zone before: #{builder.firewall_zone.inspect}"
builder.firewall_zone = zone
builder.save
pkgs = Yast::Lan.Packages
puts "packages to install: #{pkgs.inspect}"
# no confirmation popup here (InstallAll asks it in yast2 lan)
puts "install: #{Yast::Package.DoInstall(pkgs)}" unless pkgs.empty?
puts "Lan.Write: #{Yast::Lan.Write(gui: false)}"
