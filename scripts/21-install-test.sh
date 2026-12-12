#!/bin/bash
# Installation test on a fresh Debian 12 (container or disposable machine), as root:
#
#   bash scripts/21-install-test.sh <folder with the .deb files>
#
# 1. apt installs the packages (all but yast2-devtools-deb12, as the README says):
#    their Depends must be enough on a system that never had YaST;
# 2. menu entries (pkexec in a terminal) and their polkit action;
#    command line: yast lan / dns / routing / timezone;
# 3. screens (ncurses, in tmux): yast2 lan, yast2 timezone, yast2 keyboard,
#    yast2 language, yast2 ntp-client,
#    yast2 journal (system log), yast2 view_anymsg (log files),
#    yast2 services-manager (systemd units);
#    systemd-timesyncd is missing from a minimal container: the NTP module must
#    offer to install it, and install it with apt;
# 4. apt purge: no file of the packages left.
set -uo pipefail
DEBS=$(cd "${1:?usage: $0 <folder with the .deb files>}" && pwd)
export LANG=C.UTF-8 TERM=xterm DEBIAN_FRONTEND=noninteractive
failed=0

check() {   # check <label> <command...>
  local label=$1; shift
  if "$@"; then echo "PASS  $label"; else echo "FAIL  $label"; failed=1; fi
}

# screen <session> <text> [<seconds>]: waits for a text in a tmux session
screen() {
  local i
  for ((i = 0; i < ${3:-60}; i++)); do
    tmux capture-pane -p -t "$1" 2>/dev/null | grep -q -- "$2" && return 0
    sleep 1
  done
  echo "--- screen $1:"; tmux capture-pane -p -t "$1" 2>/dev/null | grep -v '^\s*$'
  return 1
}

# yast2 <module> in tmux; the session ends with the exit code of YaST
start() { tmux new-session -d -s "$1" -x 100 -y 30 "yast2 $1; echo \"exit=\$?\"; sleep 600"; }

apt-get update -qq
mapfile -t pkgs < <(ls "$DEBS"/*.deb | grep -v yast2-devtools-deb12)
check "apt installs ${#pkgs[@]} packages and their dependencies" \
  apt-get install -y -qq --no-install-recommends "${pkgs[@]}"
apt-get install -y -qq --no-install-recommends tmux >/dev/null

# menu entries: "pkexec /usr/sbin/yast2 <module>" in a terminal (no xdg-su on Debian)
check "menu entries start YaST with pkexec in a terminal" bash -c 'n=0
  for f in $(grep -l "^X-SuSE-YaST-Call=" /usr/share/applications/YaST2/*.desktop); do
    grep -q "^Exec=pkexec /usr/sbin/yast2 [a-z_-]" "$f" && grep -qx "Terminal=true" "$f" &&
      ! grep -q "xdg-su\|X-KDE-SubstituteUID" "$f" || { echo "$f"; exit 1; }
    n=$((n + 1))
  done; [ "$n" -gt 0 ]'
check "polkit action for /usr/sbin/yast2" grep -q '>/usr/sbin/yast2<' \
  /usr/share/polkit-1/actions/org.opensuse.yast.pkexec.yast2.policy

check "yast lan list" bash -c 'yast lan list 2>&1 | grep -q bootproto'
check "yast dns list" bash -c 'yast dns list 2>&1 | grep -q "Name Servers"'
check "yast routing list" bash -c 'yast routing list 2>&1 | grep -q Destination'
check "yast timezone summary" bash -c 'yast timezone summary 2>&1 | grep -q "Current Time Zone"'
check "yast keyboard summary" bash -c 'yast keyboard summary 2>&1 | grep -q "Current Keyboard Layout: english-us"'
check "yast language summary" bash -c 'yast language summary 2>&1 | grep -q "Current Language"'

start lan
check "yast2 lan: Network Settings" screen lan "Network Settings"
tmux send-keys -t lan F9
check "yast2 lan: closed by Cancel" screen lan "exit=" 30

start ntp-client
check "yast2 ntp-client: offers systemd-timesyncd" screen ntp-client "systemd-timesyncd"
tmux send-keys -t ntp-client Enter
check "yast2 ntp-client: NTP Configuration" screen ntp-client "NTP Configuration" 180
check "systemd-timesyncd installed by YaST" bash -c 'dpkg -s systemd-timesyncd 2>/dev/null | grep -q "Status: install ok installed"'
check "no chrony" bash -c '! dpkg -s chrony >/dev/null 2>&1'
tmux send-keys -t ntp-client F9
check "yast2 ntp-client: closed by Cancel" screen ntp-client "exit=" 30

start timezone
check "yast2 timezone: Clock and Time Zone" screen timezone "Clock and Time Zone"
tmux send-keys -t timezone F9
check "yast2 timezone: closed by Cancel" screen timezone "exit=" 30

start keyboard
check "yast2 keyboard: System Keyboard Configuration" screen keyboard "System Keyboard Configuration"
tmux send-keys -t keyboard M-c
check "yast2 keyboard: closed by Cancel" screen keyboard "exit=" 30

start language
check "yast2 language: Secondary Languages" screen language "Secondary Languages"
tmux send-keys -t language F9
check "yast2 language: closed by Cancel" screen language "exit=" 30

if ls "$DEBS"/yast2-journal-deb12_*.deb >/dev/null 2>&1; then
  logger -t yast-install-test "journal entry written by the installation test" 2>/dev/null || true
  start journal
  check "yast2 journal: Journal entries" screen journal "Journal entries"
  tmux send-keys -t journal M-q
  check "yast2 journal: closed by Quit" screen journal "exit=" 30
  start view_anymsg
  check "yast2 view_anymsg: dpkg log by default" screen view_anymsg "/var/log/dpkg.log"
  check "yast2 view_anymsg: no /var/log/messages" bash -c '! tmux capture-pane -p -t view_anymsg | grep -q /var/log/messages'
  tmux send-keys -t view_anymsg M-o
  check "yast2 view_anymsg: closed by OK" screen view_anymsg "exit=" 30
fi

if ls "$DEBS"/yast2-services-manager-deb12_*.deb >/dev/null 2>&1; then
  start services-manager
  check "yast2 services-manager: Services Manager" screen services-manager "Services Manager"
  check "yast2 services-manager: Default System Target" screen services-manager "Default System Target"
  # the list needs a running systemd: not in a plain container
  if [ -d /run/systemd/system ]; then
    check "yast2 services-manager: lists systemd services" screen services-manager "dbus" 60
  fi
  # keys are ignored while the services are read: press Cancel until it asks
  check "yast2 services-manager: asks Really abort?" bash -c 'for i in $(seq 12); do
    tmux send-keys -t services-manager F9; sleep 5
    tmux capture-pane -p -t services-manager | grep -q "Really abort" && exit 0
  done; exit 1'
  tmux send-keys -t services-manager F10
  check "yast2 services-manager: closed by Cancel" screen services-manager "exit=" 30
fi
tmux kill-server 2>/dev/null

check "apt purge" apt-get purge -y -qq '*-deb12'
check "no file left" bash -c '! ls -d /usr/share/YaST2 /usr/lib/YaST2 /var/log/YaST2 /var/lib/YaST2 /etc/YaST2 2>/dev/null | grep -q .'
check "no yast command left" bash -c '! command -v yast yast2 >/dev/null'

exit $failed
