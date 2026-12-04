# Étape 6 — installe les paquets YaST dans la VM de test (depuis Windows, PowerShell).
#
# Prérequis : VM VirtualBox joignable en SSH sur 127.0.0.1:2222 avec la clé
# $HOME\.ssh\yast_vm (accès root), et paquets construits dans debs\ par build.sh.
#
#   powershell -File scripts\06-install-vm.ps1
$ErrorActionPreference = "Stop"
$key = "$HOME\.ssh\yast_vm"
$ssh = @("-i", $key, "-p", "2222", "-o", "BatchMode=yes", "root@127.0.0.1")
$debsDir = Join-Path $PSScriptRoot "..\debs"

# yast2-devtools ne sert qu'à compiler
$debs = Get-ChildItem "$debsDir\*.deb" | Where-Object { $_.Name -notlike "yast2-devtools*" } |
  ForEach-Object { $_.FullName }

ssh @ssh "rm -rf /root/yast-debs && mkdir -p /root/yast-debs"
scp -i $key -P 2222 -o BatchMode=yes -q $debs root@127.0.0.1:/root/yast-debs/

# apt installe aussi les dépendances Debian (Ruby 3.1, ruby-*, hwinfo, augeas...)
ssh @ssh "export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -q --reinstall /root/yast-debs/*.deb > /root/yast-install.log 2>&1; echo apt exit=`$?"

# gems absentes de Debian 12 (mêmes versions que dans le conteneur de build)
ssh @ssh "gem install --no-document --conservative cfa:1.0.2 cheetah:1.0.0 abstract_method:1.2.1"
