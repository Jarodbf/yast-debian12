# Step 6 — installs the YaST packages in the test VM (from Windows, PowerShell).
#
# Requirements: VirtualBox VM reachable by SSH on 127.0.0.1:2222 with the key
# $HOME\.ssh\yast_vm (root access), and packages built in debs\ by build.sh.
#
#   powershell -File scripts\06-install-vm.ps1
$ErrorActionPreference = "Stop"
$key = "$HOME\.ssh\yast_vm"
$ssh = @("-i", $key, "-p", "2222", "-o", "BatchMode=yes", "root@127.0.0.1")
$debsDir = Join-Path $PSScriptRoot "..\debs"

# yast2-devtools is only needed to build
$debs = Get-ChildItem "$debsDir\*.deb" | Where-Object { $_.Name -notlike "yast2-devtools*" } |
  ForEach-Object { $_.FullName }

ssh @ssh "rm -rf /root/yast-debs && mkdir -p /root/yast-debs"
scp -i $key -P 2222 -o BatchMode=yes -q $debs root@127.0.0.1:/root/yast-debs/

# apt also installs the Debian dependencies (Ruby 3.1, ruby-*, hwinfo, augeas...)
# (the gems missing from Debian 12 are in the ruby-*-deb12 packages)
ssh @ssh "export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -q --reinstall /root/yast-debs/*.deb > /root/yast-install.log 2>&1; echo apt exit=`$?"
