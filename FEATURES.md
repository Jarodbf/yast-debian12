# YaST on Debian 12 — feature inventory

Goal: every feature of the ported YaST modules (SUSE SLE 15 SP6) available on Debian 12, with no
special setup, using what Debian uses by default. One part per module:

- [Network module](#network-module-yast2-lan) (`yast2 lan`, `yast dns`, `yast routing`, `yast2 host`)
- [Date and time modules](#date-and-time-modules-yast2-timezone-yast2-ntp-client) (`yast2 timezone`, `yast2 ntp-client`)
- [Language and keyboard](#language-and-keyboard-yast2-language-yast2-keyboard) (`yast2 language`, `yast2 keyboard`)
- [System log](#system-log-yast2-journal-yast2-view_anymsg) (`yast2 journal`, `yast2 view_anymsg`)
- [Services Manager](#services-manager-yast2-services-manager) (`yast2 services-manager`)

Legend:
- ✅ **VM**: works, checked for real on the VM (configuration applied, and reboot when stated)
- ✅ **PC**: works, checked for real on the physical PC
- ✅ **tests**: works according to the rspec tests, not checked for real yet
- ✅ **install test**: checked on a fresh Debian 12 by `scripts/21-install-test.sh` (GitHub Actions)
- ⚠️: partial, or code present but never tested on Debian
- ❌: missing, not ported, or wrong behavior on Debian — to fix
- —: not applicable on Debian / on a PC

## Network module (`yast2 lan`)

Inventory made on 2026-12-04 from the yast-network code (65 widgets, 11 interface types, 5 command
line clients), checked on the Debian 12 VM (ifupdown) and on the physical PC (NetworkManager).

### 1. Overview

| Feature | Status | Notes |
|---|---|---|
| List of the network cards (hwinfo detection) | ✅ VM | 6 Intel cards detected |
| Add / edit / delete an interface | ✅ VM | `yast2 lan` screen + scenarios |
| Installation of the needed packages ("These packages need to be installed" window) | ✅ VM | full path in the real `yast2 lan` (ncurses): "On Cable Connection" chosen, confirmation window, [Install], ifplugd installed by apt, configuration written and applied |
| Ethernet type | ✅ VM | static, DHCP, reboot |
| Bond type | ✅ VM | active-backup, **real LACP 802.3ad** (negotiation, link failure, reboot) |
| Bridge type | ✅ VM | port + reboot |
| VLAN type | ✅ VM | 802.1Q id 100 |
| Wi-Fi type | ✅ VM | real USB card; every encryption mode (see § 7) |
| Dummy type | ✅ VM | **fixed**: created by `pre-up ip link add … type dummy`, deleted by `post-down`; kept across reboots |
| TUN / TAP type | ✅ VM | **fixed**: `pre-up ip tuntap add … mode tun/tap user … group …`; owner and group applied; kept across reboots |
| InfiniBand type (IPoIB) | ✅ tests | address and IPoIB mode written; no InfiniBand hardware to test for real |
| s390 types (qeth, ctc, lcs, hsi, ficon) | — | IBM mainframes only |

### 2. General tab

| Feature | Status | Notes |
|---|---|---|
| Start "at boot" | ✅ VM | `auto` |
| Start "on hotplug" | ✅ VM | `allow-hotplug` |
| Start "manually" | ✅ VM | no `auto` line |
| Start "never" (off) | — | no ifupdown equivalent: same result as "manually" (`ifup` by hand still works) |
| Start "on cable connection" (ifplugd) + priority | ✅ VM | **fixed**: Debian `ifplugd` package (installed automatically), interface listed in `INTERFACES` of `/etc/default/ifplugd`, without `auto` line; cable unplugged → interface deconfigured, plugged back → configured again, kept across reboots; **priority** applied by the `/etc/ifplugd/action.d/yast-priority` script (only the cabled interface with the highest priority is configured, switch checked both ways); a priority change alone is now seen as a change |
| Start "on NFSroot" | — | no equivalent: written as `auto`; the interface of the NFS root is never stopped by YaST (`findmnt` detection) |
| MTU | ✅ VM | applied, kept across reboots; **fixed**: removing the MTU sets 1500 back at once (ifupdown leaves the MTU alone without `mtu` option) |
| Firewall zone | ✅ VM | **fixed**: firewalld (Debian package, nftables engine); the zones are offered even without firewalld, which apt then installs when a zone is chosen; zone kept across reboots, back to the default zone; changing only the zone does not restart the interface |
| Interface name / udev renaming (MAC or bus) | ✅ VM | MAC rule in `70-persistent-net.rules`, stanza renamed; new name active and addressed after reboot, then back to the original name |
| IPoIB mode (connected / datagram) | ✅ tests | **fixed**: `pre-up echo <mode> > /sys/class/net/$IFACE/mode` (no ifupdown option); default mode = no line |

### 3. Address tab

| Feature | Status | Notes |
|---|---|---|
| No address (bond / bridge port) | ✅ VM | `inet manual` |
| DHCP IPv4 | ✅ VM | lease obtained, reboot, lease released |
| DHCP IPv6 / IPv4+IPv6 | ✅ VM | **fixed**: writes `inet6 auto` (SLAAC + stateless DHCPv6), like the Debian installer; `inet6 dhcp` made `ifup` fail without a DHCPv6 server |
| Zeroconf / DHCP+Zeroconf (autoip) | ✅ VM | **fixed**: Zeroconf = `inet ipv4ll`; DHCP+Zeroconf = `inet ipv4ll` + `inet dhcp` (+ `inet6 auto`): 169.254.x.x address without DHCP server, given back as soon as a lease arrives (dhclient hooks of avahi-autoipd); `avahi-autoipd` installed automatically |
| iBFT | — | no ifupdown equivalent: on Debian, open-iscsi configures the iBFT interface in the initramfs; written as `manual` (YaST leaves it alone) |
| Static address, netmask or prefix | ✅ VM | |
| Host name of the address (`/etc/hosts`) | ✅ VM | **fixed**: the line was never written by the ifupdown writer; added, updated, removed with the interface |
| Additional addresses (+ `eth0:N` label) | ✅ VM | alias `enp0s8:1` active with its label, kept across reboots, removed cleanly |
| Remote address (point to point) | ✅ tests | `pointopoint` written; no point to point link in the VM |
| VLAN ID and parent card | ✅ VM | |

### 4. Hardware tab

| Feature | Status | Notes |
|---|---|---|
| Kernel module and its options | ✅ VM | **fixed**: `/etc/modprobe.d/50-yast.conf`; clearing the options now removes the line, no more piling up of empty lines |
| ethtool options | ✅ VM | **fixed**: `pre-up /usr/sbin/ethtool …` lines (SUSE forms `-K iface …` and `speed … duplex …`, separated by `;`), applied and **kept across reboots**; `ethtool` package installed automatically |
| "Blink" button | ✅ VM | `ethtool -p` (dependency of the yast2-network package) |

### 5. Bond and Bridge tabs

| Feature | Status | Notes |
|---|---|---|
| Bond ports | ✅ VM | ports set to "no address" like on SUSE |
| Bond options (7 modes offered, free text) | ✅ VM | 802.3ad + `lacp_rate`, `xmit_hash_policy`, `miimon`; active-backup |
| `ifenslave` package installed automatically | ✅ VM | |
| Adding / removing a bond port, `bond-master` | ✅ VM | **fixed**: added to / removed from the ports (`bond-slaves none` case); a virtual port (dummy, VLAN…) gets `bond-master` and `auto` instead of being in `bond-slaves` (ifenslave cannot enslave a port that does not exist yet); adding, reboot, removal checked on a test bond with a dummy port |
| Bridge ports, STP, forward delay | ✅ VM | `bridge-utils` installed automatically |

### 6. Hostname / DNS tab

| Feature | Status | Notes |
|---|---|---|
| Static host name | ✅ VM | `/etc/hostname` + `hostname` (`yast dns edit hostname=…`) |
| Host name given by DHCP | ✅ VM | **fixed**: "no" / "yes: any" / "yes: <card>"; hook `/etc/dhcp/dhclient-exit-hooks.d/yast-dhcp-hostname` (Debian's dhclient only changes the name when it is `localhost`); option enabled with ifupdown |
| "Modify DNS configuration": Only Manually / Use Default Policy / Use Custom Policy | ✅ VM | **fixed**: "Only Manually" touches nothing; "default" writes according to what manages `/etc/resolv.conf` (plain file, resolvconf, systemd-resolved); "custom" forces one of these 3 methods; the choice is kept in `/etc/YaST2/debian-network.conf` |
| DNS servers and search domains | ✅ VM | tested with a plain `/etc/resolv.conf`, with resolvconf (`dns-nameservers`) and with systemd-resolved (`resolvectl`) |

### 7. Wi-Fi

| Feature | Status | Notes |
|---|---|---|
| ESSID | ✅ VM | `wpa-ssid` |
| WPA-PSK | ✅ VM | real connection to a WPA2 access point (Realtek USB dongle), DHCP lease, router reachable |
| Open (no encryption) | ✅ VM | `wpa-key-mgmt NONE` accepted by wpa_supplicant |
| WEP (keys) | ✅ VM | **fixed**: `wpa-wep-key0..3` (hexadecimal or ASCII `s:`), default key, shared authentication; "passphrase" keys (`h:`) do not exist with wpa_supplicant (reported) |
| WPA-EAP (TLS, TTLS, PEAP, identity, certificates) | ✅ VM | **fixed**: settings accepted by wpa_supplicant (`wpa_cli get_network`); no EAP server for a full authentication |
| Mode (managed, ad-hoc, master) | ✅ VM | **fixed**: `wpa-mode 1/2` |
| Expert settings (channel, bit rate, access point) | ✅ VM | **fixed**: channel → `wpa-frequency`, `wpa-bssid`, `wpa-ap-scan`; bit rate → `wireless-rate` (wireless-tools); the network id (nwid) has no equivalent |
| Network scan (Scan button) | ✅ VM | `iwlist` (`wireless-tools`, installed automatically): 4 networks seen |

Wi-Fi card in the VM since 2026-12-05: Realtek RTL8188EUS USB dongle (`wlxd03745665bb5`), `rtl8xxxu`
driver of the 6.12 kernel from bookworm-backports, VirtualBox USB 3.0 controller; detected by YaST
(`.probe.netcard`), 4 access points seen by `iw` and `iwlist` (Scan button).

### 8. Routing tab

| Feature | Status | Notes |
|---|---|---|
| IPv4 default gateway (+ card) | ✅ VM | `gateway` option |
| IPv6 default gateway | ✅ VM | IPv6 default route applied then removed |
| Routing table: add, delete, options | ✅ VM | `up ip route add …` |
| IPv4 / IPv6 forwarding | ✅ VM | sysctl applied and removed |

### 9. Global options

| Feature | Status | Notes |
|---|---|---|
| Network setup method (backend) | ✅ VM | **fixed**: ifupdown ↔ NetworkManager (stanzas parked in `/etc/network/interfaces.yast-nm` then restored, NetworkManager profiles written then removed, **including an LACP bond**, kept across reboots with NetworkManager); "disabled" keeps the ifupdown configuration and disables `networking.service`; in NetworkManager mode, **everything stays editable on Debian** (on SUSE editing is greyed out): see § 12; repeated NetworkManager ↔ ifupdown switches without losing the SSH access |
| Enable / disable IPv6 | ✅ VM | **fixed**: sysctl; the SUSE-only KDE setting is no longer written |
| DHCP client options: client identifier, host name to send, default route through DHCP | ✅ VM | **fixed**: `send dhcp-client-identifier` / `send host-name` in `/etc/dhcp/dhclient.conf` (edited in place), default route refused by the hook `/etc/dhcp/dhclient-enter-hooks.d/yast-no-default-route`; checked by capturing the DHCP requests; no `/etc/sysconfig/network` file anymore |

### 10. Command line and packages

| Command | Status | Notes |
|---|---|---|
| `yast lan list`, `yast lan show` | ✅ VM | |
| `yast lan edit` | ✅ VM | address changed and applied |
| `yast lan add`, `yast lan delete` | ✅ VM | |
| `yast routing list / show / ip-forwarding show` | ✅ VM | |
| `yast routing add / delete` | ✅ VM | **fixed**: called the wicked writer and `/sbin/netconfig` (crash) |
| `yast dns list` | ✅ VM | |
| `yast dns edit` | ✅ VM | servers and host name; `DNS.Write` (used by other YaST modules) goes through ifupdown too |
| `yast host list` | ✅ VM | |
| "Hostnames" screen (`yast2 host`) | ✅ VM | adding, editing, deleting an `/etc/hosts` entry in the real ncurses screen; confirmation for system entries; like on SUSE, the file is rewritten (comments move to the top) |
| `yast remote` (VNC remote desktop) | — | relies on SUSE tools (vncmanager); outside the network scope; **hidden** from the `yast` control center (`Hidden=true`) |
| Installation on a fresh Debian 12 | ✅ PC | **fixed**: Ruby gems packaged as `.deb` (`apt install` is enough); NetworkManager backend detected on a Debian desktop |
| Upgrade, removal, purge of the packages | ✅ VM | `~deb12+1` → `~deb12+2` → `~deb12+3` → `~deb12+4` → `~deb12+5`, `apt remove` and `dpkg --purge` leave nothing behind (logs included), network untouched; checked by lintian |
| Translations of the interface | — | choice: English-only interface (SUSE's `yast2-trans-*` not ported) |
| "Cannot find termcap" warning | — | ncurses message when `TERM` is not set (SSH without terminal); harmless |

### 11. Out of scope

| Feature | Status |
|---|---|
| AutoYaST (`networking` profiles) | — |
| Network proposal of the SUSE installer | — |
| `remote` client (VNC) | — |

### 12. NetworkManager backend

On SUSE, YaST changes almost nothing when NetworkManager manages the network (overview greyed out,
DNS and routing read-only). On Debian, YaST reads and writes the NetworkManager profiles
(`/etc/NetworkManager/system-connections`): every feature above works in this mode too.

| Feature | Status | Notes |
|---|---|---|
| Reading the existing profiles | ✅ PC | profiles created by the Debian installer, without extension, without interface (matched by the active connection or the MAC address), long setting names (`802-3-ethernet`…), gateway in `address1=ip/prefix,gateway` |
| Editing a profile in place | ✅ PC | only the keys YaST handles change; uuid, timestamp, unknown settings and comments kept; profile rewritten only when it changes |
| New interface (Ethernet, dummy, bridge + port, VLAN, bond + ports) | ✅ PC + VM | profile created with mode 0600 and activated (`nmcli connection up`); the generic "Wired connection" profile is kept from taking the card (`[match] interface-name=!card;`) |
| Deleting an interface | ✅ PC | profile deleted |
| Start mode | ✅ PC | manual → `autoconnect=false`; on cable connection → `autoconnect-priority` |
| Addresses, aliases, MTU, MAC, ethtool, firewall zone | ✅ PC | `address1..N`, `mtu`, `cloned-mac-address`, `[ethtool]` section, `zone` |
| Wi-Fi (WPA-PSK, WPA-EAP, WEP, mode, channel, BSSID) | ✅ PC | **real connection from the `yast2 lan` screen** (WPA-PSK); **fixed**: YaST no longer interrupts the activation started by NetworkManager (the key was refused on the first try); a key kept by the secret agent is left as is |
| DNS (servers, search domains) | ✅ PC | NetworkManager global DNS: `/etc/NetworkManager/conf.d/50-yast-dns.conf`, removed when the list is emptied or when going back to ifupdown |
| Routing (default route, static routes, IPv4/IPv6 forwarding) | ✅ PC | `gateway` and `routeN=` in the profile of the connection, applied to the kernel: route with gateway and metric, route without interface (attached to the card of its gateway's network), on-link route, removal; default gateway set back on the wired card; forwarding by sysctl like with ifupdown |
| DHCP client options | ✅ PC | `dhcp-client-id`, `dhcp-send-hostname`, `dhcp-hostname`, `never-default` in **every** DHCP profile (global options, like on SUSE); checked with a dnsmasq server on a veth pair: identifier and name received, no default route despite the router option; clean return to the defaults |
| Kept across reboots | ✅ PC | profiles, addresses, routes and Wi-Fi identical after a reboot of the PC |
| In-memory profiles (`/run`) | ✅ tests | profile edited by YaST moved to `/etc`; profiles generated by NetworkManager (`nm-generated`) ignored |

## Date and time modules (`yast2 timezone`, `yast2 ntp-client`)

Ported on 2026-12-06. On Debian, YaST uses systemd-timesyncd and timedatectl instead of SUSE's
chrony, netconfig and `/etc/sysconfig/clock` (see the README for the side-by-side table). Checked on
the VM with `scripts/19-time-scenarios.rb` (53 checks) and on a fresh Debian 12 by
`scripts/21-install-test.sh`.

| Feature | Status | Notes |
|---|---|---|
| Time zone change (`yast2 timezone`) | ✅ VM, PC | `timedatectl set-timezone`; `/etc/localtime` link and `/etc/timezone` (kept by Debian's tzdata), local time, read back, back to the old zone |
| Hardware clock in UTC or local time | ✅ VM | `timedatectl set-local-rtc`; `/etc/adjtime` and read back, both ways |
| Date and time set by hand | ✅ VM | system and hardware clocks set, synchronization stopped first, then synchronized again |
| NTP servers | ✅ VM | drop-in `/etc/systemd/timesyncd.conf.d/50-yast.conf`; used by timesyncd (`timedatectl show-timesync`), clock synchronized, read back |
| No server in the list | ✅ VM | drop-in removed: Debian's `debian.pool.ntp.org` are used |
| "Dynamic" / "Static" configuration source | ✅ VM | Static writes an empty `NTP=` first (servers from DHCP dropped); read back |
| Start "Now and on boot" / "Only manually" | ✅ VM | timesyncd enabled and running / disabled and stopped, `timedatectl` NTP on / off |
| Server test | ✅ VM | real pool answers; unreachable address and unknown name refused in less than 30 s |
| Synchronize once | ✅ VM | clock one hour wrong, set right within 1 s |
| systemd-timesyncd missing | ✅ install test | YaST offers to install it and installs it with apt |
| chrony installed | ✅ tests | YaST says so and stops (never replaces a time service you chose) |
| Synchronization without daemon (timer), `iburst` / `offline`, SLP discovery | — | not offered: no equivalent with timesyncd / SUSE only |
| `yast ntp-client` command line | — | none on SUSE either; `timedatectl` |
| Language, keyboard (rest of yast2-country) | ✅ | see [Language and keyboard](#language-and-keyboard-yast2-language-yast2-keyboard) |

## Language and keyboard (`yast2 language`, `yast2 keyboard`)

Ported on 2026-12-12, in `yast2-country-deb12`. SUSE writes `/etc/sysconfig/language`, installs language
packages with libzypp and uses console keymaps (`localectl set-keymap`, `/etc/vconsole.conf`); Debian has
none of these. Checked on the VM with `scripts/22-language-keyboard-scenarios.sh` (45 PASS, original files
restored) and in the screens, and on the physical PC (45 PASS).

| Feature | Status | Notes |
|---|---|---|
| Languages offered | ✅ VM, PC | every UTF-8 locale of Debian (318: `fr_BE`, `nl_BE`, `de_AT`, `ca_ES@valencia`…), not only the ~60 of YaST; names from glibc ("French (Belgium)", in text mode "French (Belgium) - Francais (Belgique)"), time zone suggested from `zone.tab` |
| Primary language | ✅ VM | locale generated if needed, then `localectl set-locale`, which Debian writes to `/etc/default/locale`; `LANGUAGE` follows (`fr_BE:fr`) |
| Secondary languages | ✅ VM | their locales are generated (`/etc/locale.gen`, `locale-gen`); unticked ones are commented out again |
| Previous primary language | ✅ VM | its locale stays generated (users may still use it) |
| Non-UTF-8 locales (`fr_FR ISO-8859-1`…) | ✅ tests | never touched |
| Language packages (SUSE) | — | none on Debian: translations come with each package |
| Keyboard layout | ✅ VM | `localectl --no-convert set-x11-keymap`: `/etc/default/keyboard`, read by graphical sessions and by console-setup; no `/etc/vconsole.conf` |
| Text console | ✅ VM | reloaded at once (`keyboard-setup.service`, as at boot) |
| Open desktop session (X11) | ✅ VM (KDE Plasma), PC (SDDM login screen) | changed at once, no logout: `udevadm trigger` (as `keyboard(5)` says) and `setxkbmap` on each X display (as the Debian installer), read back and set again when Xorg undoes it, so no variant or option of the previous layout is left |
| Preview while choosing | ✅ VM | keymap compiled with `ckbcomp` (console-setup) and loaded with `loadkeys`; Cancel restores the previous one |
| Non-Latin layouts (Russian, Greek, Armenian…) | ✅ VM | a `us` layout is put first (`us,ru`), Alt+Shift switches, as the Debian installer does (same list of layouts as keyboard-configuration) |
| Layouts offered | ✅ VM | every XKB layout and variant of Debian (578: `be-oss`, `fr-bepo`, `ch-legacy`…), not only the 50 of YaST; the YaST ones are converted to XKB (`ch-fr` → `ch` + `fr`), the others are named by XKB (translated by xkb-data when YaST runs in another language) |
| Model and options of `/etc/default/keyboard` | ✅ VM | kept |
| Console font | — | console-setup chooses it from the locale (`/etc/default/console-setup`); YaST no longer writes one |
| Adapt keyboard / time zone to the language | ✅ VM | keyboard: the layout Debian gives to the locale, from the table of keyboard-configuration used by the Debian installer (`fr_BE` → Belgian, `fr_CH` → French (Switzerland), `es_MX` → Latin American, `fr_FR` → `fr` `latin9`); YaST's own suggestions only when Debian has none |
| Command line | ✅ VM, install test | `yast language summary/list/set`, `yast keyboard summary/list/set` |

## System log (`yast2 journal`, `yast2 view_anymsg`)

Ported on 2026-12-12. Debian 12 installs no syslog daemon by default: there is no
`/var/log/messages`, the system log is the systemd journal (persistent, in `/var/log/journal`).

| Feature | Status | Notes |
|---|---|---|
| Journal entries (last 24 hours by default) | ✅ VM, PC | `yast2 journal` (yast-journal, unchanged: it runs `journalctl`) |
| Filters: time interval, current or previous boot, units, files, priority | ✅ VM, PC | `journalctl --list-boots --quiet` parsed the same way on Debian's systemd 252 |
| Text search in the entries | ✅ tests, PC | 17 letters typed in 1.9 s instead of 19.5 s for 7,000 entries: the entries were formatted again for each letter (yast-journal `debian12`) |
| "System Log" entry of the control center | ✅ VM | the journal module is shown as "Systemd Journal"; the file viewer entry became "Log Files" |
| Log files viewer (`yast2 view_anymsg`) | ✅ VM, PC, install test | default files: `/var/log/dpkg.log`, `/var/log/apt/history.log`, `/var/log/YaST2/y2log`, and `/var/log/syslog` when rsyslog is installed; missing files of a list written by an older version are left out, and a missing default (`*/var/log/messages`) becomes the first log with content |
| `/var/log/messages` missing (SUSE default) | ✅ tests | the viewer offers the journal module, which apt now finds (`yast2-journal` → `yast2-journal-deb12`); before: "Unable to locate package yast2-journal" |
| `yast journal` command line | — | none on SUSE either: `journalctl` |

## Services Manager (`yast2 services-manager`)

Ported on 2026-12-12. yast-services-manager drives systemd (`systemctl` and the `Yast2::Systemd` classes of
yast2), Debian's init system too: used unchanged (`yast2-services-manager-deb12`). Checked on the VM with a test
unit created for the purpose, every change confirmed with `systemctl is-active` / `is-enabled`.

| Feature | Status | Notes |
|---|---|---|
| List of services: start mode, state, description | ✅ VM, PC | `systemctl list-unit-files` / `list-units`; the screen opens in 18 s instead of 39 s on the PC (130 services, 78 targets): yast2 read each unit with two `systemctl` calls, now one call for all (same states, checked) |
| Start / Stop (applied with Apply or OK) | ✅ VM, PC | summary of changes, then "Apply all changes?" |
| Start mode: On Boot / Manually / On Demand | ✅ VM, PC | On Demand only for services with a socket unit; sockets with a dash in their name (`systemd-networkd.socket`) were ignored by yast2, fixed |
| Show Details | ✅ VM, PC | `systemctl status` |
| Show Log | ✅ VM, PC | opens the journal module, filtered on the unit (hence the dependency on `yast2-journal-deb12`) |
| Default system target | ✅ VM | read; list from systemd (targets with `AllowIsolate=yes`); not changed during the tests |
| Control center entry (group System) | ✅ VM | |
| Cancel asks "Really abort?" | ✅ install test | |
| `yast services-manager` command line | — | none on SUSE either: `systemctl` |

## Partitioner (`yast2 partitioner`, `yast2 storage`)

Ported on 2026-12-13 (first milestone). libstorage-ng and yast-storage-ng with Debian's tools: parted 3.5 plus
sfdisk (util-linux) for the partition types parted 3.5 cannot handle, lvm2, mdadm (`/etc/mdadm/mdadm.conf`),
cryptsetup; missing tools are installed by apt when a feature is used. Checked on the VM on 3 spare 2 GiB disks,
each change confirmed with `lsblk`, `blkid`, `parted`/`sfdisk -l`, `/etc/fstab`, `/etc/crypttab`.

| Feature | Status | Notes |
|---|---|---|
| Reading the disks (MS-DOS, GPT, extended/logical, swap, RAID, LVM, LUKS) | ✅ VM | real MS-DOS partition types read with `sfdisk --json` (parted 3.5 does not give them) |
| New partition table (GPT, MS-DOS) | ✅ VM | removes the devices above it (RAID, LVM, LUKS), unmounting them first if asked |
| Add a partition: size, role, file system, mount point | ✅ VM | ext4, XFS in the screens; mounted at once, `/etc/fstab` by UUID, comments of fstab kept |
| Installation of the needed packages | ✅ VM | "xfsprogs needs to be installed" window → apt; lvm2, mdadm, cryptsetup likewise |
| Partition id (swap, RAID, LVM, NTFS, FAT…) | ✅ VM | parted flags, otherwise `sfdisk --part-type` (MS-DOS byte, GPT GUID) |
| Swap partition | ✅ VM | `swapon` at once, fstab |
| Software RAID (MD) | ✅ VM | RAID1 through the Y2Storage API; `ARRAY` line in `/etc/mdadm/mdadm.conf`, assembled after reboot |
| LVM: volume group, logical volume | ✅ VM | through the Y2Storage API; read back by the Partitioner |
| Encryption (LUKS2) | ✅ VM | through the Y2Storage API; `/etc/crypttab` line, removed with the device |
| Delete (partitions, RAID, VG, encrypted volume) | ✅ VM | fstab and crypttab lines removed |
| bcache (cache set, backing device, cache mode) | ✅ VM | `make-bcache` + sysfs (Debian has no `bcache` command); bcache-tools installed by apt |
| Missing tools of the hardware (multipath-tools, dmraid, mdadm, bcache-tools) | ✅ VM (bcache), rspec | window "needs to be installed to fully analyze the system" → apt, devices set up |
| Local apt sources (`file:`, `cdrom:`) kept out of the candidate disks | ✅ rspec | replaces the zypper repositories of y2packager |
| Resize: shrink and grow (ext4, Btrfs, XFS grow only) | ✅ VM | mounted grow for all three, mounted shrink for Btrfs; ext4 shrink after "Unmount"; parted 3.5 questions answered on stdin |
| Btrfs: file system, subvolumes, noCoW, quotas and size limits | ✅ VM | btrfs-progs installed by apt; `/usr/bin/btrfs` path; qgroups read as text with btrfs-progs 6.2 |
| Btrfs snapshots (snapper) | — | only offered during an installation, as on SUSE |
| Move, tmpfs | ⏳ | not tested yet |
| NFS | — | needs yast2-nfs-client, not ported |
| Multipath, DM RAID (BIOS RAID), iSCSI, FCoE, DASD | — | no hardware in the VM (tools offered when detected) |
| Snapshots (snapper) | — | SUSE's snapper setup is only offered during an installation |
| `update-initramfs` after a RAID change | — | not run (only needed for a RAID used at boot) |

## Work done, in order

1. ~~**DNS**~~: done on 2026-12-04 (`scripts/09-dns-tests.sh`, 18 checks OK on the VM).
2. ~~**DHCP client options**~~: done on 2026-12-04 (`scripts/10-dhcp-client-tests.sh`, 26 checks OK on the VM).
3. ~~**ethtool options**~~: done on 2026-12-04 (scenarios `ethtool`, `ethtool-check` after reboot, `unethtool`).
4. ~~**Dummy, TUN and TAP interfaces**~~: done on 2026-12-04 (scenarios `virtual`, `virtual-check` after reboot, `unvirtual`).
5. ~~**Backend switch**~~: done on 2026-12-04 (`scripts/11-backend-switch.sh`, with automatic rollback).
6. ~~**Full Wi-Fi**~~: done on 2026-12-05 (`scripts/12-wifi-options-test.sh`, 34 checks OK on the real Wi-Fi card; real WPA2 connection).
7. ~~**Real-world checks**~~: done on 2026-12-05 (scenarios `forwarding`, `ipv6gw`, `hosts`, `module`, `ipv6off/on`,
   `rename` + `rename-check` after reboot + `unrename`). 4 fixes: `/etc/hosts`, `bond-master`, module options,
   KDE setting. Still without equivalent (—): start modes off / NFSroot (ifplugd: see 10).
8. ~~**Last ❌**~~: done on 2026-12-05 (`scripts/14-zeroconf-dhcp-hostname.sh`, 8 checks OK on the VM):
   Zeroconf and DHCP+Zeroconf, host name from DHCP, IPoIB mode (rspec tests); iBFT without equivalent.
9. ~~**Firewall zone with firewalld**~~: done on 2026-12-05 (`scripts/15-firewall-zone.rb`: firewalld installed by
   YaST, zone applied, reboot, zone change and back to the default zone).
10. ~~**Start on cable connection (ifplugd)**~~: done on 2026-12-05 (`scripts/16-startmode.rb`: ifplugd installed,
    cable unplugged / plugged back, reboot, priorities between enp0s8 and a veth pair, back to `auto`).
11. ~~**Remaining checks**~~: done on 2026-12-05 (scenarios `mtu`, `alias`, `bondadd`, `bonddel` with reboot;
    `yast2 host` screen and installation window driven in tmux). 2 fixes: MTU removed, virtual bond ports.
    VNC module hidden from the control center.
12. ~~**Every feature with NetworkManager**~~: done on 2026-12-05 (`scripts/17-nm-scenarios.rb`, 11 scenarios OK on
    the PC without ever touching the SSH access card; 2 NetworkManager ↔ ifupdown round trips on the VM), then
    on 2026-12-06 static routes, DHCP options and a reboot of the PC.
13. ~~**Package quality**~~: done on 2026-12-06 (lintian, `scripts/18-package-lifecycle.sh`: upgrade, removal, purge,
    installation on a system without YaST).
14. ~~**Date and time modules**~~: done on 2026-12-06 (`yast2 ntp-client` with systemd-timesyncd, `yast2 timezone`
    with timedatectl; `scripts/19-time-scenarios.rb` all PASS on the VM). Their features are listed in the README,
    "Date and time modules".
15. ~~**System log**~~: done on 2026-12-12 (`yast2-journal-deb12`, log files viewer with Debian's files; installation
    test on a fresh Debian 12 and the control center on the VM).
16. ~~**Services Manager**~~: done on 2026-12-12 (`yast2-services-manager-deb12`, yast-services-manager unchanged;
    start, stop, start mode, details and log of a test unit on the VM; installation test).
17. ~~**Language and keyboard**~~: done on 2026-12-12 (locales, `/etc/default/locale`, `/etc/default/keyboard`;
    `scripts/22-language-keyboard-scenarios.sh` all PASS on the VM; installation test).
18. **Partitioner** (first milestone done on 2026-12-13): `libstorage-ng-deb12` + `yast2-storage-ng-deb12`, replacing
    the stand-in `yast2-storage-compat-deb12`; partition, format, mount, RAID, LVM, LUKS and deletion checked on
    spare disks of the VM, 9687 rspec examples. Then (2026-12-13/20): missing tool window, bcache, resize and Btrfs in
    the ncurses screens. Next: the RAID, LVM and encryption wizards driven in ncurses.
