# YaST for Debian 12

A port of [YaST](https://yast.opensuse.org/), the system administration tool of SUSE and openSUSE
(SLE 15 SP6 branch), to Debian 12 "bookworm": in text mode (ncurses) and on the command line,
shipped as `.deb` packages.

The rule of the port: YaST adapts to what a Debian 12 system already uses by default. It does not
bring SUSE's tools along (no wicked, chrony, netconfig, `/etc/sysconfig`…), so a machine configured
with YaST stays a plain Debian machine, which you can keep managing with the usual Debian tools.

| Ported module | Commands | On Debian, it configures |
|---|---|---|
| Network settings, DNS, routing, host names | `yast2 lan`, `yast dns`, `yast routing`, `yast2 host` | **ifupdown** (`/etc/network/interfaces`, default of a server install) or **NetworkManager** (default of a desktop install, fully editable, unlike on SUSE) |
| Date and time | `yast2 timezone` | time zone and hardware clock with **timedatectl** |
| NTP configuration | `yast2 ntp-client` | **systemd-timesyncd**, Debian's default time service |
| Language | `yast2 language` | **locales**: `/etc/locale.gen` + `locale-gen`, main language in `/etc/default/locale` |
| Keyboard layout | `yast2 keyboard` | **keyboard-configuration** (`/etc/default/keyboard`), applied to the console by console-setup |
| System log | `yast2 journal` | reads the **systemd journal** (Debian keeps no `/var/log/messages`) |
| Services Manager | `yast2 services-manager` | starts, stops and enables **systemd** services, sets the default target |

Every module is checked on a Debian 12 virtual machine and on a physical PC.
[FEATURES.md](FEATURES.md) lists the features of each module and how they were checked;
[PORTING.md](PORTING.md) explains how YaST was ported and what differs from SUSE.
The other YaST modules are not ported yet (see below). The interface is in English only.

## What is ported

The **network**, **date and time**, **language**, **keyboard**, **system log** and **services manager** modules are ported so far, with the YaST foundation they need.

✅ ported and tested on Debian 12 · ❌ not ported · — SUSE only, no point on Debian

| Group | YaST module | SUSE package | Status |
|---|---|---|---|
| Network | Network Settings (`yast2 lan`), DNS, routing | yast2-network | ✅ ifupdown and NetworkManager |
| Network | Hostnames (`/etc/hosts`) | yast2-network | ✅ |
| Network | Remote Administration (VNC) | yast2-network | ❌ hidden: relies on SUSE tools |
| Network | Proxy | yast2-proxy | ❌ |
| Network | NTP Configuration | yast2-ntp-client | ✅ systemd-timesyncd |
| Network | NFS client / NFS server | yast2-nfs-client, yast2-nfs-server | ❌ |
| Network | Samba / Windows domain | yast2-samba-client, yast2-samba-server | ❌ |
| Network | iSCSI initiator / target | yast2-iscsi-client, yast2-iscsi-lio-server | ❌ |
| Network | DHCP / DNS / FTP / TFTP / mail servers | yast2-dhcp-server, yast2-dns-server, yast2-ftp-server, yast2-tftp-server, yast2-mail | ❌ |
| Network | LDAP / Kerberos client (authentication) | yast2-auth-client | ❌ |
| Software | Software management, repositories | yast2-packager | — apt and its own tools |
| Software | Online update, add-on products, registration | yast2-online-update, yast2-add-on, yast2-registration | — SUSE only |
| System | Boot loader (GRUB 2) | yast2-bootloader | ❌ |
| System | Partitioner | yast2-storage-ng | ❌ |
| System | Services Manager (systemd) | yast2-services-manager | ✅ unchanged: Debian uses systemd too |
| System | Date and time | yast2-country | ✅ timedatectl |
| System | Language | yast2-country | ✅ locales, `/etc/default/locale` |
| Hardware | Keyboard layout | yast2-country | ✅ `/etc/default/keyboard` (XKB) |
| System | System log (systemd journal) | yast2-journal | ✅ unchanged: journalctl is Debian's default too |
| System | Log files (`/var/log/…`) | yast2 | ✅ dpkg, apt, YaST logs (no `/var/log/messages` on Debian) |
| System | Kernel settings | yast2-tune | ❌ |
| System | Kernel dump | yast2-kdump | ❌ |
| System | Snapshots (Snapper) | yast2-snapper | ❌ |
| System | `/etc/sysconfig` editor | yast2-sysconfig | — no `/etc/sysconfig` on Debian |
| Hardware | Printer | yast2-printer | ❌ |
| Hardware | Sound | yast2-sound | ❌ |
| Hardware | Hardware information | yast2-hardware-detection | ❌ (the detection library is ported, for the network cards) |
| Security and users | User and group management | yast2-users | ❌ |
| Security and users | Firewall | yast2-firewall | ❌ (the firewall zone of an interface is set from the network module) |
| Security and users | Security center | yast2-security | ❌ |
| Security and users | AppArmor | yast2-apparmor | ❌ |
| Security and users | sudo | yast2-sudo | ❌ |
| Virtualization | Hypervisor and tools | yast2-vm | ❌ |
| Installation | SUSE installer, AutoYaST | yast2-installation, autoyast2 | — SUSE only |

<details>
<summary><b>YaST foundation</b>: what is ported in detail</summary>

✅ ported and tested on Debian 12 · ➖ partly (only what the ported modules need) · ❌ not ported

| Component | Status | Notes |
|---|---|---|
| YaST engine, YaST library, `yast` control center | ➖ | built and packaged; tested through the ported modules |
| Text interface (ncurses) | ✅ | |
| Graphical interface (Qt) | ❌ | not built: text mode only |
| Package management | ➖ | apt replaces SUSE's libzypp, to install the packages a module needs (firewalld, ifplugd, systemd-timesyncd…) |
| Storage | ➖ | small stand-in for SUSE's storage library (`yast2-storage-compat`), only what the network module needs |
| Translations | ❌ | English only |

</details>

<details>
<summary><b>Network module</b>: what is ported in detail</summary>

✅ ported and tested on Debian 12 · ❌ not ported

Every feature was checked on a Debian 12 virtual machine and on a physical PC (Ethernet, bond with
LACP, bridge, VLAN, Wi-Fi, dummy, TUN/TAP, DNS, routing, DHCP options, firewall zones with firewalld,
cable-connection start mode with ifplugd…).

| Component | Status | Notes |
|---|---|---|
| Network module (`yast2 lan`): cards, addresses, Wi-Fi, bond, bridge, VLAN… | ✅ | screens and command line (`yast lan …`) |
| ifupdown backend (`/etc/network/interfaces`) | ✅ | default of a Debian server install |
| NetworkManager backend (profiles in `/etc/NetworkManager`) | ✅ | default of a Debian desktop install; fully editable (read-only on SUSE) |
| Switching between ifupdown and NetworkManager | ✅ | from the Global Options tab |
| DNS and host name (`yast dns`) | ✅ | plain `resolv.conf`, resolvconf, systemd-resolved, NetworkManager global DNS |
| Routing (`yast routing`) | ✅ | default gateways, static routes, IP forwarding |
| Host names (`yast2 host`, `/etc/hosts`) | ✅ | |
| Firewall zone of an interface | ✅ | with firewalld (installed by YaST when needed) |
| wicked backend (SUSE) | ❌ | does not exist on Debian, replaced by ifupdown |
| Remote desktop (`yast remote`, VNC) | ❌ | relies on SUSE tools; hidden from the control center |
| AutoYaST profiles, network proposal of the SUSE installer | ❌ | SUSE installation only |
| s390 network types (qeth, ctc, lcs…) | ❌ | IBM mainframes only |

Every feature of the SUSE network module works on Debian ([FEATURES.md](FEATURES.md) has the full
list), except these few, which have no Debian equivalent:

| Feature | Behavior on Debian |
|---|---|
| Start mode "never" | same as "manually": no `auto` line, `ifup` by hand still works |
| Start mode "on NFSroot" | written as "at boot" |
| iBFT address | Debian's open-iscsi configures this interface in the initramfs |

</details>

<details>
<summary><b>Date and time modules</b>: what is ported in detail</summary>

| Feature | On SUSE | On Debian |
|---|---|---|
| Time synchronization service | chrony (`chronyd`) | systemd-timesyncd, installed and enabled by default on Debian |
| NTP servers | `/etc/chrony.conf` | drop-in `/etc/systemd/timesyncd.conf.d/50-yast.conf` (`NTP=`); with no server, Debian's `debian.pool.ntp.org` |
| Servers from DHCP ("Dynamic") | netconfig | dhclient hook of Debian's systemd-timesyncd; "Static" ignores them (empty `NTP=` first) |
| Start: now and on boot / manually | chronyd service | `timedatectl set-ntp`, service enabled or disabled |
| Synchronize without daemon (timer) | `yast-timesync.timer` | ❌ not offered: timesyncd is light enough to run |
| Server test, "Synchronize now" | `chronyd -q` | built-in SNTP query (RFC 4330), clock set with `date` |
| `iburst` / `offline` server options | chrony options | ❌ hidden: timesyncd has none |
| NTP server discovery by SLP | yast2-slp | ❌ SUSE only |
| Time zone | `/etc/sysconfig/clock`, `zic`, `/etc/localtime` | `timedatectl set-timezone` |
| Hardware clock in UTC or local time | `/etc/adjtime`, `hwclock` | `timedatectl set-local-rtc` |
| Set the date and time by hand | `date`, `hwclock` | same (time synchronization stopped first) |
| initrd rebuilt after a change | dracut | not needed on Debian |

If **chrony** is installed (it replaces systemd-timesyncd on Debian), `yast2 ntp-client` says so and
stops: it never removes a time service you chose.

</details>

## Installation

The project is shipped as `.deb` files, attached to each
[release](https://github.com/Jarodbf/yast-debian12/releases) (or in the folder `debs/` once built).
Copy them to the Debian 12 machine, then install them all with apt, which also pulls their Debian
dependencies:

```sh
sudo apt install ./libyui-*.deb ./ruby-*.deb ./yast2-*.deb
```

`yast2-devtools-deb12` is only needed to build the other packages: you can leave its file out
(installing it does no harm).

| Package | Content |
|---|---|
| `yast2-network-deb12` | the network module (`yast2 lan`, `yast lan`, `yast dns`, `yast routing`, `yast host`) |
| `yast2-deb12` | the YaST library and the `yast` / `yast2` commands |
| `yast2-core-deb12`, `yast2-ruby-bindings-deb12`, `yast2-ycp-ui-bindings-deb12` | the YaST engine |
| `yast2-hardware-detection-deb12` | hardware detection (uses Debian's `hwinfo`) |
| `libyui-deb12`, `libyui-ncurses-deb12` | the text user interface |
| `ruby-cfa-deb12`, `ruby-cheetah-deb12`, `ruby-abstract-method-deb12` | Ruby gems missing from Debian 12 |
| `yast2-ntp-client-deb12` | time synchronization (`yast2 ntp-client`, systemd-timesyncd) |
| `yast2-journal-deb12` | system log viewer (`yast2 journal`, systemd journal) |
| `yast2-services-manager-deb12` | systemd services (`yast2 services-manager`) |
| `yast2-country-deb12` | date and time (`yast2 timezone`), language (`yast2 language`), keyboard (`yast2 keyboard`) |
| `yast2-storage-compat-deb12` | a small stand-in for SUSE's storage library |

Packages YaST needs only for some features (`ifplugd`, `firewalld`, `ifenslave`, `bridge-utils`,
`wireless-tools`, `avahi-autoipd`…) are installed by YaST itself, with apt, when you choose these
features.

### Checking where a package comes from

The packages of a release are not built on a personal computer: GitHub Actions builds them
([`.github/workflows/build.yml`](.github/workflows/build.yml)) in a clean Debian 12 container, from
this repository and from the YaST sources at the commits listed in `MANIFEST.txt` (the same as in
[`scripts/00-fetch-sources.sh`](scripts/00-fetch-sources.sh)). Each `.deb` gets a signed
*build provenance attestation*: it ties the exact file (its SHA-256) to the workflow run, the
repository and the commit that built it. To check a downloaded file, with the
[GitHub CLI](https://cli.github.com/):

```sh
gh attestation verify yast2-network-deb12_4.6.11.deb12+6_amd64.deb --repo Jarodbf/yast-debian12
```

The answer names the workflow and the commit; a file changed after the build, or built elsewhere,
is refused. `SHA256SUMS` only checks that the download is complete
(`sha256sum -c --ignore-missing SHA256SUMS`).

The builds are **reproducible**: built again from the same sources, the packages are identical,
byte for byte. Before each release the workflow builds everything a second time from a new clone and
compares, then installs the packages on a fresh Debian 12 and opens the YaST screens. You can rebuild
a release yourself, with Docker, and compare it with the published files:

```sh
docker run --rm -v "$PWD/scripts:/s:ro" debian:12 bash /s/20-rebuild-release.sh deb12-6
```

`MANIFEST.txt` (commits of the YaST sources) and `BUILDENV.txt` (versions of the Debian packages
used for the build) are attached to each release from `deb12-7` on. A rebuild made much later can
differ if Debian 12 updated the compiler or Ruby in the meantime: `BUILDENV.txt` says which versions
to use then.

## Usage

Run as root:

```sh
yast                 # control center: lists the available modules
yast2 <module>       # a module in the text interface, e.g. yast2 lan
yast <module> help   # the command line of a module, e.g. yast lan help
```

| Module | Screen | Command line |
|---|---|---|
| Network settings | `yast2 lan` | `yast lan list`, `yast lan help` |
| DNS, host name | `yast2 dns` | `yast dns list` |
| Routing | `yast2 routing` | `yast routing list` |
| Host names (`/etc/hosts`) | `yast2 host` | `yast host list` |
| Date and time | `yast2 timezone` | `yast timezone summary` |
| NTP configuration | `yast2 ntp-client` | none: use `timedatectl` |
| Language | `yast2 language` | `yast language summary`, `yast language set lang=fr_BE languages=fr_BE,en_US` |
| Keyboard layout | `yast2 keyboard` | `yast keyboard summary`, `yast keyboard set layout=french-ch`, `yast keyboard set layout=be-oss` |
| System log (systemd journal) | `yast2 journal` | none: use `journalctl` |
| Services Manager | `yast2 services-manager` | none: use `systemctl` |
| Log files (dpkg, apt, YaST) | `yast2 view_anymsg` | none |

From a desktop (GNOME, KDE Plasma, Xfce…), each module also has an entry in the applications menu
(System / Settings). It opens the text interface in a terminal window and asks for the administrator
password first, with **pkexec** (polkit), Debian's standard way to run a program as root from the
desktop: the root password, or your own if you are in the `sudo` group. `pkexec` is a recommended
package of `yast2-deb12`, installed by apt by default.

Network: YaST detects which tool manages the network (ifupdown or NetworkManager). To switch from one to
the other, use **Global Options → Network Setup Method** in `yast2 lan`.

## Upgrade and removal

Install the new `.deb` files the same way: apt upgrades the installed packages. To remove YaST:

```sh
sudo apt remove '*-deb12'     # the system configuration (network, time…) is left untouched
sudo apt purge '*-deb12'      # also removes the YaST logs (/var/log/YaST2)
```

## Building

The packages are built in a Debian 12 container. From the project folder, fetch the YaST sources
first (into `src/`, at the commits the published packages were built from):

```sh
bash scripts/00-fetch-sources.sh
docker run -dit --name yast-deb12 --privileged -v "$PWD:/work" debian:12
docker exec yast-deb12 bash /work/build.sh deps libyui libyui-ncurses devtools core \
  ycp-ui-bindings ruby-bindings hardware-detection gems yast2 storage-compat network \
  country ntp-client journal services-manager
```

The YaST sources are in `src/`, one Git repository per component. The components changed for
Debian come from the `debian12` branch of their forks
([yast-network](https://github.com/Jarodbf/yast-network/tree/debian12),
[yast-yast2](https://github.com/Jarodbf/yast-yast2/tree/debian12),
[yast-devtools](https://github.com/Jarodbf/yast-devtools/tree/debian12),
[yast-ruby-bindings](https://github.com/Jarodbf/yast-ruby-bindings/tree/debian12),
[yast-country](https://github.com/Jarodbf/yast-country/tree/debian12),
[yast-ntp-client](https://github.com/Jarodbf/yast-ntp-client/tree/debian12)); the other ones
are used unchanged from the upstream `SLE-15-SP6` branch.
`build.sh` builds them with the `/usr` prefix and writes the packages to `debs/`; run it without
arguments to see every step. The tests run with:

```sh
docker exec yast-deb12 bash /work/build.sh network-test  # network module
docker exec yast-deb12 bash /work/build.sh time-test     # date and time modules
```

`build.sh check` runs lintian on the packages, refuses CRLF line endings and writes `SHA256SUMS`.
GitHub Actions runs the same steps on each push; on a `deb12-N` tag it also attests the packages
and prepares a draft release.

`scripts/` holds the checks run on the test machines (network: backend switch, Wi-Fi, DNS, DHCP,
NetworkManager scenarios…; date and time scenarios; package upgrade and removal; installation
test; rebuild of a release).

## Licenses

This repository (build script, test scripts, documentation) is licensed under the GPL 2.0 only,
like YaST: see [LICENSE](LICENSE).

YaST is licensed under the GPL 2.0, libyui under the LGPL 2.1 or 3.0, and the bundled gems under
the MIT license (cheetah, abstract_method) or the LGPL 3.0 (cfa). Each package has its
`/usr/share/doc/<package>/copyright` file.
