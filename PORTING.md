# Porting YaST (ncurses) to Debian 12 — differences from SUSE

Upstream reference: branch `SLE-15-SP6` (see `src/MANIFEST.txt` for the exact commits).

| Component            | Upstream version | Commit  |
|----------------------|------------------|---------|
| libyui               | 4.6.4 (SO 16)    | 78f246a |
| yast-core            | 4.6.0            | e9f082f |
| yast-devtools        | 4.6.1            | 60e368e |
| yast-ycp-ui-bindings | 4.6.0            | b996152 |
| yast-ruby-bindings   | 4.6.2            | 59de3b7 |
| yast-yast2           | 4.6.9            | 8cf46b1 |
| yast-network         | 4.6.11           | f8d210e |
| yast-country         | 4.6.7            | 8c09621 |
| yast-ntp-client      | 4.6.0            | 185c931 |

## Step 1 — survey (Debian 12.15, x86_64)

### Available in Debian 12
- Ruby 3.1, rake, bundler, ruby-rspec, ruby-nokogiri, ruby-simpleidn, ruby-augeas,
  ruby-fast-gettext 2.0.3 (yast-ruby-bindings requires `< 3.0`: OK), ruby-gettext
- augeas 1.14 (lenses, tools, libaugeas-dev)
- **hwinfo / libhd-dev 21.82**: the real SUSE detection library is packaged
  → `yast-hardware-detection` (SCR agent `.probe`) can be built instead of stubbed.
- Build chain: cmake 3.25, g++ 12, autotools, flex, bison, boost 1.74, ncurses 6.4, doxygen
- Network: ifupdown 0.8.41, iproute2, isc-dhcp-client, vlan, bridge-utils, ifenslave, resolvconf

### Missing from Debian 12 → to build or install as gems
- **libyui** (all packages): not in bookworm → built from the SUSE sources
  (no version conflict possible with a Debian package).
- Gems: `cfa` (>= 0.6.4), `cheetah`, `abstract_method`, `yast-rake`, `packaging_rake_tasks`.

### Out of scope (not built)
- libyui-qt*, libyui-*-pkg (libzypp), libyui-rest-api, libyui-bindings.

### SUSE dependencies of yast-network and planned handling
| SUSE dependency              | Use in yast-network                             | Planned handling |
|------------------------------|-------------------------------------------------|------------------|
| yast2-pkg-bindings (`Pkg`)   | no direct call; through `Package.*` (yast2)     | `PackageSystem` reimplemented on dpkg/apt |
| `Package.Installed/InstallAll/Install` | 15 calls                              | same |
| yast2-hardware-detection     | `.probe.netcard/.modem/.isdn/.dsl`              | built against Debian's libhd |
| yast2-storage-ng (`Y2Storage`) | 3 calls (network root iSCSI/NFS, wicked)      | stub: "no network root" |
| yast2-proxy (`Proxy`)        | 1 import (`install_inf_convertor`, installation) | stub |
| yast2-packager               | package proposal during installation            | stub |
| yast2-perl-bindings          | yast2: MailTable, DnsServerAPI, SLPAPI (.pm)    | not required by yast-network → not installed |
| yast2-xml                    | AutoYaST                                        | not required in ncurses mode |
| wicked (146), netconfig (20), sysconfig (101), HOSTNAME (54) | backends/IO   | `ifupdown` backend (step 4) |

## Step 2 — foundation

### Installation choices
- Prefix **`/usr`** (YaST hardcodes `/usr/lib/YaST2`, `/usr/share/YaST2`…).
- `build.sh` packages each component as a `.deb` (`dpkg-deb`) named `<component>-deb12`,
  version `<upstream>~deb12+N`. One package per component (library + headers),
  unlike the SUSE `-devel` split.
- Dependencies computed by `dpkg-shlibdeps`; `shlibs` file and `ldconfig` trigger generated.
- CMake libraries installed in the Debian multiarch directory
  (`/usr/lib/x86_64-linux-gnu`, libyui plugins in `.../yui/`) instead of `/usr/lib64` (SUSE).
- Gems missing from Debian (`cfa`, `cheetah`, `abstract_method`, `yast-rake`,
  `packaging_rake_tasks`): system-wide `gem install` in the container, versions recorded in
  `logs/gems-versions.txt`. The three gems used at run time (`cfa`, `cheetah`,
  `abstract_method`) are packaged by the `gems` step as `ruby-cfa-deb12`, `ruby-cheetah-deb12`,
  `ruby-abstract-method-deb12` (files of `lib/` in `vendor_ruby`, version hardcoded instead of
  reading the gem's `VERSION` file, like gem2deb); `yast2-deb12` depends on them.

### Source patches (`debian12` branch of each repository)
| Repository    | Commit  | Difference |
|---------------|---------|------------|
| yast-devtools | 84670e0 | `AX_CHECK_DOCBOOK` also looks in `/usr/share/xml/docbook/stylesheet/docbook-xsl` (Debian path) |
| yast-yast2    | e0f2312 | `PackageSystem` rewritten on dpkg-query / apt-cache / apt-get, `DEBIAN_NAMES` table (SUSE → Debian names); new stand-in `Pkg` module (warning + empty value for every call) |
| yast-yast2    | f0a7e7e | `yast2-funcs`: libyui plugins also searched in `/usr/lib/<triplet>/yui` |
| yast-network  | 855a61a, 380c2e9 | `ag_udev_persistent` without `YaPI` (yast2-perl-bindings not ported): fallback `_()`, untranslated error messages |
| yast-ruby-bindings | f8f0d2a | `FindRuby.cmake`: library name `RUBY_SO_NAME` (`ruby-3.1`) and headers `rubyarchhdrdir` (Debian multiarch) |

The sources are changed directly when that is the cleanest solution;
SUSE tools are replaced by their Debian equivalents (apt/dpkg…) rather than ported.

### Package management (replaces libzypp / yast2-pkg-bindings)
- `Package` / `PackageSystem`: same API, dpkg/apt implementation.
  - `Installed`: package installed (`dpkg-query`) or provided by an installed package (`Provides`).
  - `Available`: `apt-cache policy` candidate or virtual package (`Reverse Provides`).
  - `DoInstallAndRemove`: `apt-get -y install/remove` (Recommends included, like SUSE),
    `apt-get update` when a package has no candidate; output in the y2log.
  - SUSE names translated (`NetworkManager` → `network-manager`, `wpa_supplicant` → `wpasupplicant`…);
    `wicked`, `sysconfig`, `ndiswrapper` → no equivalent (never installed).
  - `InstallKernel`: always true (modules provided by `linux-image-*`).
  - Limits: no license acceptance, no package selector, no `--root`
    (`Installation.destdir` ignored).
- `Pkg`: stand-in module; every call is logged (warning) and returns
  `[]`, `{}`, `true`, `false` or `nil` depending on the function. The features that really
  depend on it (repositories, products, patches) do not work.

### Storage (replaces yast2-storage-ng)
`compat/y2storage/lib/y2storage.rb` → package `yast2-storage-compat-deb12`.
Only `StorageManager.instance.staging.filesystem_in_network?(mp)` is provided, implemented
with `findmnt` (NFS, CIFS, Ceph…) and `lsblk -s -o TRAN` (iSCSI, FCoE).
Since 2026-12-13 the real library replaces it: `yast2-storage-ng-deb12` (Provides, Replaces and
Conflicts `yast2-storage-compat-deb12`), see "Storage: the Partitioner" below.

### Missing SUSE modules, not stubbed (only loaded outside the normal mode)
- `AutoInstall` (AutoYaST), `Proxy` (install.inf conversion), `Packages` (yast2-packager, remote VNC).

### Step 3 — `yast2 lan` starts in ncurses (2026-12-02)
Remaining errors in the y2log, expected as long as the ifupdown backend does not exist:
- default wicked backend: `/usr/sbin/wicked`, `/etc/sysconfig/network/{config,dhcp,routes}` missing;
- `/usr/bin/systemctl` missing in the Docker container (present on a real Debian 12);
- `/etc/YaST2/ProductFeatures` missing (file written by the SUSE installer; defaults used);
- agent `.etc.install_inf` missing (provided by yast2-installation; useless outside installation);
- `lan.desktop` not found: the file is named `org.opensuse.yast.LAN.desktop` (harmless).

### Step 4a — ifupdown backend: reading
New code in yast-network, `src/lib/y2network/ifupdown/` (modeled on `wicked/`):

| File | Role |
|------|------|
| `interfaces_file.rb` | interfaces(5) parser: `iface`, `auto`/`allow-auto`, `allow-hotplug`, `allow-*`, `source` (globs), `source-directory` (names `^[a-zA-Z0-9_-]+$`), `\` continuations, loop protection; each stanza keeps its file and line (for writing) |
| `connection_configs_reader.rb` | stanzas → `ConnectionConfig`: Ethernet, Bridge, Bonding, VLAN, Wireless (+ detected hardware type) |
| `routes_reader.rb` | `gateway` → default route; `up`/`post-up` `ip route add|replace …` and `route add …` |
| `dns_reader.rb` | `dns-nameservers`/`dns-search` (resolvconf) + `/etc/resolv.conf`; `static`/`resolvconf`/`systemd-resolved` policy depending on the `/etc/resolv.conf` link |
| `hostname_reader.rb` | `/etc/hostname` + `hostname`; no install.inf; `dhcp_hostname` = `:none` |
| `interfaces_reader.rb` | wicked's hardware detection, without `wicked firmware interfaces` |
| `config_reader.rb` | puts everything together; inherits from the wicked reader (missing interfaces, sysctl) |
| `config_writer.rb` | **temporary**: writes nothing, reports an error |
| `backends/ifupdown.rb` | `:ifupdown` backend (package `ifupdown`) |

ifupdown → YaST model mapping:
- `auto` → startmode `auto`; `allow-hotplug` → `hotplug`; none → `manual`.
- combined `inet`/`inet6` methods: static (either) → `static`; dhcp + dhcp/auto → `dhcp`;
  dhcp only → `dhcp4`; inet6 dhcp/auto only → `dhcp6` (SLAAC treated as dhcp6); `ipv4ll` → `autoip`;
  `manual` → `none`.
- 1st static address (inet of the interface) = main address; the others (inet6, `eth0:N`,
  repeated `address` lines) = aliases `_1`, `_2`… (`label` = suffix `N` of the `eth0:N` aliases).
- `address` without prefix or `netmask` → /32 (/128 in IPv6), like ifupdown.
- `hwaddress [ether] MAC` → `lladdress`; `mtu`; `description`.
- bridge: `bridge_ports` (`none` → none), `bridge_stp`, `bridge_fd`.
- bond: `bond-slaves` (or, when `none`, the interfaces with `bond-master`); other `bond-*` →
  driver options (`bond-xmit-hash-policy` → `xmit_hash_policy=`).
- VLAN: `vlan-raw-device`, otherwise name `eth0.100` / `vlan100`.
- Wi-Fi: `wpa-ssid`/`wireless-essid`, `wpa-psk`; `wpa-conf` not read (logged).

Changes in the existing code:
- yast2 `NetworkService`: `:ifupdown` backend (service `networking`, package `ifupdown`), default;
  Debian detection without the `network.service` alias (NetworkManager if enabled and ifupdown only
  configures `lo`, otherwise ifupdown if installed); `ifupdown?` / `is_ifupdown`.
- yast-network `Config.system_source`: `:wicked` only when wicked is the backend, otherwise `:ifupdown`;
  used by `Lan.read_config` and the `routing` client instead of a hardcoded `:wicked`.

Result (2026-12-02): 52 rspec tests, 49 OK on the first run (3 failures due to the test itself,
fixed); `yast2 lan` shows the whole demo configuration (bond, bridge, VLAN, alias, Wi-Fi).

Known reading limits:
- `mapping` stanzas and `rename` directive ignored (logged);
- `up` commands other than routes ignored (kept as is when writing);
- interfaces configured by the firmware (iBFT) not detected;
- multiple routing tables (`ip route add … table N`) read into the main table (option kept).

### Step 4b — ifupdown backend: writing
New files in `src/lib/y2network/ifupdown/`:

| File | Role |
|------|------|
| `interfaces_file.rb` | each file is kept in chunks (raw text, `iface` stanzas, `auto`/`allow-*` lines); only the changed chunks are regenerated, the rest (comments, unknown stanzas, `mapping`, layout) is written back unchanged |
| `stanza_builder.rb` | YaST connection → `inet`/`inet6`/alias stanzas; handled options are replaced in place (original spelling `bridge_ports`/`bridge-ports` kept), other options kept |
| `routes_writer.rb` | default route → `gateway` of the static stanza; other routes → `up ip [-6] route add …`; unchanged routes kept as is |
| `dns_writer.rb` | depending on the policy read: `/etc/resolv.conf`, `dns-*` options (resolvconf, or `resolv.conf.d/base`), or `/etc/systemd/resolved.conf.d/50-yast.conf` |
| `config_writer.rb` | drives the writing and applying |

Writing order (`ConfigWriter#write`): drivers and udev rules (generic writers) → connection stanzas → routes
→ DNS → `ifdown` of the changed interfaces that are up (`ifquery --state`), with the old configuration still
on disk → files saved, `/etc/hostname`, `/etc/hosts` → `ifup` of the changed interfaces that were up,
started at boot (`auto`), or `allow-hotplug` and present. `ifdown`/`ifup` are skipped when
`Lan.write_only` is true (installation, AutoYaST, tests).

Writing choices:
- unchanged connection (`==` with the old one) → no stanza touched;
- new interface → `/etc/network/interfaces.d/<name>` if this folder is included (`source`/`source-directory`),
  otherwise end of `/etc/network/interfaces`; file name compatible with `source-directory` (`eth1.100` → `eth1_100`);
- start mode: `auto`/`nfsroot` → `auto`; `hotplug`/`ifplugd` → `allow-hotplug`; `manual`/`off` → no line;
  an existing line of the right type stays in place; `eth0:N` aliases have their own `auto` line;
- methods: `dhcp` → `inet dhcp` + `inet6 dhcp` (or `auto` if it was already `auto`); `dhcp4`/`dhcp6` → one
  family only; `static` → `inet static` and/or `inet6 static` depending on the addresses; `none` → `inet manual`;
  `autoip` → `inet ipv4ll`;
- `address A.B.C.D` + `netmask` style kept if it was used; quotes of `wpa-ssid`/`wpa-psk` kept;
- bond: `bond-slaves none` (+ `bond-master` on the ports) kept as long as the ports do not change;
  otherwise explicit list in `bond-slaves`;
- host name: `/etc/hostname` + `hostname`; "host name from DHCP" not supported (logged).

yast2 `NetworkService`: with ifupdown, `ReloadOrRestart` no longer restarts everything (the writer already did
targeted `ifdown`/`ifup`): `ifup -a` + enabling `networking.service` if the backend changes; `Restart` =
`systemctl restart networking` (or `ifdown -a` / `ifup -a` without systemd); the `network` service (SUSE alias)
is replaced by the service of the backend when the alias does not exist.

Known writing limits at this step (several were lifted later, see below):
- comments inside a changed stanza are lost (those of an unchanged stanza are kept);
- `bond-master` is neither added nor removed on the ports when the list of ports changes;
- routes without interface go to the interface whose network contains the gateway, otherwise they are not
  written (warning);
- `wpa-conf`, EAP, WEP keys: not written;
- udev rules reloaded only if `udevadm` is installed (missing from Docker images);
- `Lan.Write` still writes `.sysconfig.windowmanager.KDE_USE_IPV6` (SUSE): harmless failure, logged.

Result (2026-12-02): 78 rspec tests OK; real test `scripts/05-test-write.sh` (yast2 lan in an isolated
network namespace): route added, eth1 DHCP → static, DNS updated in the stanza and in
`/etc/resolv.conf`, rest of the files intact; `ifup` run on the changed interface started at boot.

### Step 6 — Debian 12 VM (VirtualBox)
"debian 12" VM (Debian 12.15, systemd, udev, ifupdown 0.8.41, NetworkManager installed):
`enp0s3` = NAT/DHCP (SSH access 127.0.0.1:2222, never changed by the tests), `enp0s8` = internal network
`yasttest` (test card). Installed by `scripts/06-install-vm.ps1`: `apt install` of the `.deb` files
(except yast2-devtools); no `gem install` anymore since the `ruby-*-deb12` packages (2026-12-05).

Smoke test (2026-12-04): `.probe.netcard` sees enp0s3 and enp0s8; `Package.Installed("NetworkManager")`
translated to `network-manager`; backend detected as `:ifupdown` (NetworkManager enabled, but ifupdown configures
enp0s3); ifupdown reading without problem (enp0s3 dhcp4/hotplug, static DNS, host name).

Real `yast2 lan` test (2026-12-04), enp0s8 static 192.168.50.1/24, start "At Boot Time":
- file created `/etc/network/interfaces.d/enp0s8` (`auto enp0s8` / `iface enp0s8 inet static` /
  `address 192.168.50.1/24`), `/etc/network/interfaces` unchanged;
- address active at once (udev rules reloaded, `ifup enp0s8`), no error window;
  NetworkManager sees enp0s8 as "connected (externally)" and leaves it alone;
- `systemctl restart networking`: enp0s3 (allow-hotplug) and enp0s8 (auto) come back;
- VM reboot: enp0s8 has 192.168.50.1/24 at boot, `networking.service` active.
Scenarios on enp0s8 (`scripts/07-vm-scenarios.rb`, YaST code without UI, configuration really applied,
check of the file, of `ip` and of the reading back) — all OK on 2026-12-04:

| Scenario | Checked |
|----------|---------|
| route / unroute | `up ip route add 10.20.0.0/16 via 192.168.50.254` written, route active, read back; then removed |
| vlan / unvlan | `vlan` package installed by `PackageSystem` (apt-get); `enp0s8.100` 802.1Q id 100 at 192.168.100.1/24; deleted (link and file) |
| bridge / unbridge | `bridge-utils` installed; br0 192.168.50.1/24 with enp0s8 as port (`inet manual`), **survives a reboot**; deleted, enp0s8 gets its address back |
| bond / unbond | `ifenslave` installed; bond0 active-backup 192.168.60.1/24, enp0s8 as port; deleted |
| dhcp | `inet dhcp` written and read back (not applied: no DHCP server on the internal network) |
| static | back from DHCP → static, enp0s8 up again |

DHCP for real (2026-12-04) — VirtualBox's built-in DHCP server on the `yasttest` network
(`VBoxManage dhcpserver add --network=yasttest --server-ip=192.168.50.254 --netmask=255.255.255.0
--lower-ip=192.168.50.100 --upper-ip=192.168.50.199 --enable`, then `VBoxManage dhcpserver start
--network=yasttest`: otherwise it only starts when the VM is powered on):

| Scenario | Checked |
|----------|---------|
| dhcp-live | static → `inet dhcp` written and applied: lease 192.168.50.101 obtained, `dhclient` running for enp0s8, read back as dhcp4; `/etc/resolv.conf` unchanged, DNS working |
| dhcp-check | after a VM reboot: same lease obtained at boot, `dhclient` running |
| static | DHCP → static: 192.168.50.1/24, lease released (no DHCP address nor `dhclient` left for enp0s8) |

Real LACP (2026-12-04) — 4 cards added to the VM, wired two by two by the internal networks
`lacp-a` (enp0s9 ↔ enp0s16) and `lacp-b` (enp0s10 ↔ enp0s17). Facing the YaST bond, an LACP partner
(`scripts/08-lacp-partner.sh`): Linux 802.3ad bond in the `lacppeer` namespace, acting as the switch.

| Scenario | Checked |
|----------|---------|
| lacp | 802.3ad bond with 1 port: `bond-lacp-rate fast`, `bond-xmit-hash-policy layer3+4`, `bond-miimon 100` active in `/proc/net/bonding`, read back |
| lacp2 | bond1 (enp0s9 + enp0s10) `mode=802.3ad miimon=100 lacp_rate=fast xmit_hash_policy=layer3+4`, ports configured the way YaST's bond dialog does (no address, hotplug): LACP negotiation succeeded (partner MAC received, one aggregator for the 2 ports), ping through the aggregate |
| lacp2-failover | enp0s9 cut: traffic goes on through enp0s10; enp0s9 comes back into the aggregate |
| lacp2-check | **after a reboot**: bond1 up at boot with its 2 ports, negotiates again with the partner, ping OK |

Artifact of the test environment, not of YaST: VirtualBox's internal network only delivers frames
to the original MAC address of a card; the 2nd port of a bond (which takes the MAC of the 1st) received
nothing. The test scripts put the ports in promiscuous mode; a real switch learns the MACs.

Fix from this test: NetworkManager (installed on the VM) still managed the bond ports and ran
DHCP on them, because it only reads `/etc/network/interfaces` when it starts. The ifupdown writer
now runs `nmcli device set <card> managed no` for the interfaces it configures (and `yes`
for those it removes), only when NetworkManager is running.

Fixes from these tests (yast-network):
- `Backends::Ifupdown#packages_for` + `Lan.Packages`: the "packages" step of yast2 lan installs
  `bridge-utils`, `ifenslave`, `vlan`, `wpasupplicant` depending on the connection types used;
- after `ifdown`, the global addresses of the changed interfaces are flushed (`ip address flush`):
  otherwise a configuration changed without being applied, or a previous failed `ifup`, made
  `ifup` fail ("RTNETLINK answers: File exists");
- a file of `interfaces.d` left empty by the removal of an interface is deleted.

Harmless messages in the y2log: `network.service` (SUSE alias) not found,
reading of `dev_port` in `/sys/class_net/…` (upstream).

### Real-world checks (priority 7, 2026-12-05)
Fixes:
- `/etc/hosts`: the ifupdown writer did not call the Host module; the "address name" line of a
  static interface is now added / updated, and removed with the interface.
- `bond-master`: the option is added to or removed from a port when the list of ports of a bond
  changes (`bond-slaves none` case), even if the connection of the port did not change.
- Module options (`/etc/modprobe.d/50-yast.conf`): clearing the options removes the `options` line
  (an empty table left the old ones); the `.modules` agent adds an empty line at each write,
  consecutive empty lines are merged afterwards.
- IPv6: the SUSE-only `/etc/sysconfig/windowmanager` setting (KDE_USE_IPV6) is no longer written.

No ifupdown equivalent (documented behavior, no error): start mode "never" (= manual),
"ifplugd" + priority (= `allow-hotplug`, later implemented with ifplugd, see below), "NFSroot" (= `auto`);
firewall zone (no firewalld by default, later implemented, see below). udev renaming checked with two
reboots (`enp0s8` → `yt0` → `enp0s8`).

### Zeroconf, host name from DHCP, IPoIB (2026-12-05)
- DHCP+Zeroconf (SUSE's `dhcp+autoip`): `iface X inet ipv4ll` then `iface X inet dhcp`. ifupdown
  starts `avahi-autoipd`, then dhclient; the dhclient hooks of the `avahi-autoipd` package stop it
  when a lease is obtained and start it again when DHCP fails. These hooks act on every DHCP
  interface as soon as `avahi-autoipd` is installed (Debian's behavior, not YaST's).
- Host name from DHCP (`DHCLIENT_SET_HOSTNAME`): dhclient exit hook
  `yast-dhcp-hostname`, the choice (any / one card) is noted on its `# YAST_DHCP_HOSTNAME=` line.
  Name applied at each lease (BOUND, RENEW, REBIND, REBOOT), `/etc/hostname` is not changed
  (temporary name, like on SUSE); "no" removes the hook and sets the static name back.
- IPoIB mode: `pre-up echo connected|datagram > /sys/class/net/$IFACE/mode`.
- iBFT: no ifupdown equivalent (open-iscsi configures the interface in the initramfs).

### Firewall zone: firewalld (2026-12-05)
Debian 12 installs `nftables` (service disabled, everything allowed) but not firewalld; zones are
a firewalld concept, and YaST's firewall code (`y2firewall`) only talks to firewalld. Choice:
**firewalld from the Debian archive** (1.3.3, `FirewallBackend=nftables`: the rules stay nftables rules).
- Without firewalld, the General tab still offers the default zones (block, dmz, drop, external,
  home, internal, public, trusted, work); choosing a zone adds `firewalld` to the packages installed
  by apt before writing (YaST confirmation window), then `Lan.Write` assigns the zones
  (`firewall-cmd --permanent --zone=… --change-interface=…`).
- There is no `ZONE=` in `/etc/network/interfaces`: the zone is read from the permanent configuration
  of firewalld. A change of the zone alone neither rewrites nor restarts the interface.
- Installing firewalld enables it: all incoming traffic is blocked except the services of the zone (in
  "public", the default zone: ssh, dhcpv6-client). Do not enable `nftables.service` at the same time.
- On SUSE (no `/etc/debian_version`), the screen keeps "Firewall is not installed.".

### Start "on cable connection": ifplugd (2026-12-05)
SUSE's STARTMODE=ifplugd → **Debian `ifplugd` package** (added to `Lan.Packages`).
- The interface is listed in `INTERFACES` of `/etc/default/ifplugd` and has neither `auto` nor `allow-hotplug`:
  the daemon runs `ifup` when a cable is plugged in, `ifdown` when it is removed (`/etc/ifplugd/action.d/ifupdown`).
  YaST only keeps its own names in the list; `auto` / `all` are left alone.
- `Lan.Write` stops the daemon of the changed interfaces before `ifdown` (with `-q`, stopping does not
  deconfigure), does not run `ifup` itself on these interfaces, then restarts `ifplugd.service`.
- **Priority** (IFPLUGD_PRIORITY ≠ 0: only one interface active, the cabled one with the highest priority): script
  `/etc/ifplugd/action.d/yast-priority`, written by YaST, which deconfigures the others while keeping their link up
  (to see the cable). The priorities are on its `# YAST_IFPLUGD_PRIORITIES=` line (dpkg-reconfigure does not keep
  the comments of `/etc/default/ifplugd`). For the interface of the event, the script trusts ifplugd
  and not `carrier`, still renegotiating right after `ifup`.
- Bug fixed for SUSE too: the priority was not part of equality (`Yast2::Equatable`); a priority
  changed alone was never written.
- On the VM, `ifplugd.service` starts after `network-online.target`: it waits for `NetworkManager-wait-online`
  (60 s, because of the LACP partner ports managed by NetworkManager before they move into the netns).

### Remaining checks (2026-12-05)
- **MTU**: ifupdown only sets the MTU when it has the `mtu` option; when YaST removes it, the writer sets
  1500 back (`ip link set … mtu 1500`) after `ifdown` (except InfiniBand, whose default differs).
- **Virtual bond ports** (dummy, VLAN, TAP…): YaST sets every port to "hotplug" (wicked creates
  virtual ports on demand). With ifupdown, `allow-hotplug` never fires for a device that does not exist
  yet, and ifenslave can only enslave an existing port from `bond-slaves`. A virtual port is therefore
  written `auto` with `bond-master <bond>` (its own `ifup` creates and enslaves it) and is no longer
  listed in `bond-slaves`; the reader merges `bond-slaves` and the `bond-master` lines.
- **VNC module** (`org.opensuse.yast.Remote.desktop`): `Hidden=true`, the control center no longer
  shows it; `yast remote` still exists.
- Driving ncurses in tmux: Esc alone means "Cancel"; shortcuts go through `M-<letter>`
  (Alt), buttons through the function keys shown at the bottom.

### `yast` control center: first group empty (2026-12-05)
`clients/menu.rb` (yast-yast2) computed the group shown at startup before removing the groups
without modules. On Debian the first group of the list is empty: it was hidden, but it was the one
filling the right panel (empty under "System" until something moved). The first group
is now taken after filtering. Checked in the tmux session of the VM.

### Physical PC, fresh Debian 12 (2026-12-05)
Debian 12.15 desktop (NetworkManager), AX88179 USB Ethernet adapter (SSH access, managed by
NetworkManager, never changed) and Intel 7265 Wi-Fi card (`wlo1`).
- **Fixed**: `apt install` of the `.deb` files seemed to be enough, but `yast2 lan` stopped on
  "cannot load such file -- cheetah": the gems were only installed by `gem install` in the
  VM script. They are now in packages (`gems` step, see step 2). Second
  error found next: `abstract_method` and `cheetah` read a `VERSION` file outside `lib/`.
- After the fix, with no preparation: `yast2 lan list` sees both cards, backend detected as
  `NetworkManager`, the wizard opens with the SUSE warning ("Network is currently handled by
  NetworkManager…", since lifted, see below), readable tabs, exit without writing.
- Interface in English even with `LANG=fr_FR.UTF-8`: the translations (`yast2-trans-*` on SUSE,
  `yast-translations` repository) are not ported — English only by choice.

### VM: Wi-Fi card (2026-12-05)
Realtek RTL8188EUS USB dongle (0bda:8179) passed to the VM by a VirtualBox USB filter.
- Debian 12's 6.1 kernel: only the "staging" driver `r8188eu` handles it; the firmware loads
  (`firmware-realtek`, `non-free-firmware` component) but no network is seen.
- **6.12 kernel from bookworm-backports**: `rtl8xxxu` driver; with VirtualBox's USB 2.0 (EHCI) controller,
  "failed to parse EFuse"; with the **USB 3.0 (xHCI)** controller, the dongle works.
  The 6.1 kernels stay installed (GRUB menu "Advanced options").
- NetworkManager runs its own network scans on a card it manages, which makes the `iw` / `iwlist`
  scans fail: `nmcli device set <card> managed no` before a manual scan. Once the
  card is declared in `/etc/network/interfaces` by YaST, NetworkManager leaves it alone anyway.
- YaST detects the dongle (`.probe.netcard`, Wi-Fi type); the YaST foundation works the same on 6.12.

### Full NetworkManager backend (2026-12-05)
On SUSE, in NetworkManager mode, YaST greys out the overview, DNS and routing. On Debian,
YaST reads and writes NetworkManager's "keyfile" profiles (new files in
`src/lib/y2network/network_manager/`):
- `keyfile.rb`: INI file that keeps the order, comments and unknown keys; an empty section
  written by NetworkManager (`[proxy]`) is kept, a section emptied by YaST is removed;
  long setting names accepted (`802-3-ethernet`, `802-11-wireless`, `802-11-wireless-security`).
- `profiles.rb`: profiles of `/etc/NetworkManager/system-connections` and of `/run` (every file
  name, except hidden files and backups `~`, `.bak`, `.dpkg-*`…). Profile chosen for a card:
  by interface name, otherwise by active connection, otherwise by MAC address; on a tie, the active one,
  then the one that starts by itself, then the highest priority, then the one in `/etc`.
- `profile_reader.rb` / `profile_writer.rb`: profile ↔ YaST connection mapping.

  | YaST | NetworkManager |
  |---|---|
  | DHCP / DHCP4 / DHCP6 / static | `ipv4.method` / `ipv6.method` = `auto`, `manual`, `ignore`, `disabled` |
  | Zeroconf, DHCP+Zeroconf | `link-local`, `auto` + `link-local=enabled` |
  | Addresses and aliases | `address1..N` (YaST's temporary 0.0.0.0 address is never written) |
  | Routes | `gateway`, `routeN=dest/prefix,gateway,metric` |
  | Start manually / on cable connection | `autoconnect=false` / `autoconnect-priority` |
  | Global DHCP options | `dhcp-client-id`, `dhcp-send-hostname`, `dhcp-hostname`, `never-default` |
  | ethtool options `-K` / `-s` | `[ethtool] feature-*`, `speed`, `duplex`, `auto-negotiate` |
  | Bond, bridge, VLAN, TUN/TAP, Wi-Fi | sections `[bond]`, `[bridge]`, `[vlan]`, `[tun]`, `[wifi]`, `[wifi-security]`, `[802-1x]` |
  | DNS | global DNS: `conf.d/50-yast-dns.conf` (`[global-dns]`, `[global-dns-domain-*]`) |
- `config_reader.rb`: reads `/etc/network/interfaces` first (NetworkManager leaves these cards to
  ifupdown), then the profiles for the other cards. `Config.system_source` chooses this reader on
  Debian when NetworkManager is the backend.
- `config_writer.rb`: writes only the profiles of the changed connections, then `nmcli connection
  reload` and `nmcli --wait 30 connection up` of the changed connections (masters first);
  `nmcli general reload` if the DNS changed. A card still described in `/etc/network/interfaces`
  and changed moves to NetworkManager (stanza parked).
- Screens unlocked on Debian: overview without warning, DNS, IPv4/IPv6 forwarding, routing table and
  buttons.

Findings on the PC and the VM, all fixed:
- the profiles of the Debian installer have no `.nmconnection` extension and no `interface-name`;
  the old syntax puts the gateway in `address1=ip/prefix,gateway`;
- a generic profile without interface took a card YaST had just configured (stolen bond
  port): when an Ethernet profile is created, the card is excluded from the generic profiles with
  `[match] interface-name=!card;`;
- the `nm-generated` profiles of `/run` (cards without configuration) are not a configuration:
  they are no longer converted into ifupdown stanzas when going back to ifupdown;
- the global DNS is only written when the DNS changes (it pinned the DHCP servers during the switch) and
  it is removed when going back to ifupdown;
- `nmcli device set X managed no` (set by YaST when switching to ifupdown) survives NetworkManager
  restarts in `/run/NetworkManager/devices`: when switching back to NetworkManager, enp0s3 stayed
  unmanaged (SSH lost). This state is now cleared even when NetworkManager is not running yet;
- when switching to ifupdown, NetworkManager, still running, took the bond re-created by ifenslave and
  gave it its address back ("Address already assigned"): it is stopped before the `ifup` runs, and a failed
  `ifup` of a card released by NetworkManager is retried once after cleaning;
- `ifup` of a DHCP card without server blocks for about a minute: the card of the default route
  (SSH access) is now brought up first.

First real use (2026-12-06): the PC connected to Wi-Fi from the `yast2 lan` screen.
- **Fixed**: the first save failed ("Secrets were required, but not provided") with
  the right key. `nmcli connection reload` lets NetworkManager start the new profile by itself;
  YaST's `nmcli connection up`, run 0.4 s later, cut the WPA negotiation in progress, which
  wpa_supplicant took for a wrong key (`WRONG_KEY`, network blocked for 10 s). YaST now waits
  up to 3 s for NetworkManager to start a profile that was not active, and only runs
  `connection up` otherwise. Checked on the PC: Wi-Fi profile re-created by YaST, connected on the first try.
- SUSE behavior kept: when a card is set to DHCP, YaST offers to remove the static default
  route ("A static default route is defined…"). If accepted, it removes the gateway
  from the wired profile; the default route then comes from the DHCP of the Wi-Fi.
- Static routes and DHCP options checked on the PC (scenarios `routes`, `unroutes`, `dhcp`,
  `undhcp` of `scripts/17-nm-scenarios.rb`, all OK, no YaST fix needed):
  - routes are numbered in order: routes of the card, then routes without interface
    attached through their gateway;
  - NetworkManager ignores veth pairs (udev rule `85-nm-unmanaged.rules`) unless they
    are named `eth[0-9]*`: the DHCP test uses `eth9`;
  - the client identifier is sent as type 0 (`00:` + text); as the options are global, the
    PC's Wi-Fi got them too during the test (new address, no default route),
    then got its address back.
- PC reboot: profiles (fingerprints), active connections, addresses, routes (dm0 with its three
  routes, wired gateway, Wi-Fi) identical before and after; Wi-Fi reconnected by itself, `yast routing
  list` reads the routes back.

Checks: PC (SSH access through a USB adapter never changed, fingerprint of its profile identical from
start to end), `scripts/17-nm-scenarios.rb`: `noop`, `dummy`, `dummy-edit`, `dummy-manual`,
`bridge`, `vlan`, `wifi` (test key, never activated), `dns`, `undns`, `cleanup` all OK. VM:
`scripts/11-backend-switch.sh` with two NetworkManager ↔ ifupdown round trips, all checks
OK, LACP bond up again without warning. rspec: 469 examples, 0 failures.

### Package quality: lintian, upgrade, removal (2026-12-06)
Package revision raised to `~deb12+2`. New common finishing step (`tidy_package` in
`build.sh`, called by `make_deb`):
- stripped binaries and libraries (`strip --strip-unneeded`), `.so` files with mode 0644, executable bit
  removed from files that are neither ELF nor scripts, 0444 files set to 0644, `.gitignore` files removed;
- compressed man pages, links redone (`yast.8.gz -> yast2.8.gz`, otherwise `man yast` is broken);
- `/usr/share/doc/<package>/copyright` (license and origin of each repository: LGPL-2.1/3 for libyui,
  GPL-2.0 for YaST, MIT / LGPL-3.0 for the gems) and `changelog.gz`;
- dependencies: `ruby3.1` for `yast2-ruby-bindings-deb12` (`y2start`), `ruby` for
  `yast2-core-deb12` (`ybcdump`); no dependency on essential packages anymore (tar, hostname,
  util-linux);
- `yast2-deb12`: `postrm` script removing `/var/log/YaST2` and `/var/lib/YaST2` on purge.

Still reported by lintian, harmless: `RUNPATH`
`/usr/lib/YaST2/plugin` (YaST plugins), `.la` files (plugin loading), package names
different from the SONAMEs.

Lifecycle checked on the VM (`scripts/18-package-lifecycle.sh`, all checks OK):
upgrade `~deb12+1` → `~deb12+2` (gems installed by `gem install` replaced by the packages),
`apt remove` (no file of the packages left, `yast` command gone), `dpkg --purge` (no
`/etc/YaST2`, `/usr/share/YaST2`, `/usr/lib/YaST2`, `/var/lib/YaST2`, `/var/log/YaST2` left),
installation again on a system without YaST. After each phase: network files, services and addresses
identical, gateway and DNS reachable. PC upgraded to `~deb12+2`, profiles unchanged.

### Full rebuild and new tests (2026-12-06)
Packages rebuilt from scratch as `~deb12+3` (descriptions and changelogs in English).

New unit tests (yast-network, `debian12` branch):
- `test/y2network/network_manager/debian_profile_roundtrip_test.rb` (29 examples) and
  `test/y2network/ifupdown/roundtrip_test.rb` (23 examples): every kind of connection is written
  by YaST, read back and compared: each boot protocol, IPv4/IPv6 aliases, MAC, MTU, start modes
  and priority, IPv4/IPv6 routes with gateway and metric, IPv6 default route, Wi-Fi (open, WPA-PSK,
  WEP ASCII/hexadecimal/passphrase keys, PEAP, TTLS, TLS, ad-hoc and access point modes, channel
  and band), bridge, VLAN, TUN, TAP, dummy. On ifupdown, a second write of what was read back must
  change no file.
- **Bug found and fixed**: a hexadecimal WEP key typed the YaST way (`01-23-45-67-89`) was written
  as is into the NetworkManager profile, which NetworkManager rejects; the separators are now
  removed (the ifupdown backend already did it).
- SUSE tests adapted to the intended Debian behavior, each with a test of the Debian case:
  list of backends (`ifupdown` added), `DNS.Write` through the system backend,
  `yast dns edit` allowed with NetworkManager on Debian, the "network disabled" writer
  (ifupdown on Debian, nothing applied). `build.sh network-test` runs them: 331 examples, 0 failures.

Whole yast-network suite (2246 examples, run in one process like upstream):
24 failures, all in the VNC module (`y2remote`), which needs the SUSE `Packages` module
(yast2-packager, not ported; the module is hidden on Debian). `ntp_server_test.rb` cannot be loaded
for the same reason (yast2-packager). Run file by file, a few more SUSE tests fail only because they
rely on modules loaded by other test files (upstream test isolation, not a Debian difference).

Real tests with `~deb12+3`, all OK:
- VM: package lifecycle (upgrade `+2` → `+3`, remove, purge, install again), the 26 ifupdown
  scenarios of `07-vm-scenarios.rb` (routes, VLAN, bridge, bond, LACP with failover, ethtool,
  virtual interfaces, forwarding, IPv6 gateway, `/etc/hosts`, module options, IPv6 off/on, real
  DHCP), DNS tests (plain, manual, resolvconf, systemd-resolved, host name), DHCP client options,
  backend switch (two NetworkManager ↔ ifupdown round trips, then "disabled").
- PC: upgrade `+2` → `+3` (profiles unchanged), the 15 NetworkManager scenarios of
  `17-nm-scenarios.rb`, access link untouched throughout.

Incident on the PC: the `wifi` scenario of `17-nm-scenarios.rb` reused the existing Wi-Fi connection
of `wlo1` (written when the card had no profile yet): the real profile was overwritten with the test
network, then deleted by `cleanup`. The scenario now leaves a card with a real Wi-Fi connection
alone (SKIP).

### Default gateway of another interface removed (2026-12-06, `~deb12+4`)
Found when the Wi-Fi of the PC was set up again with `yast2 lan` (DHCP): the access link
(`Wired connection 1`, static, `address1=192.168.1.148/24,192.168.1.1`) lost its gateway, and the
default route moved to `wlo1`. Cause: when an interface is set to DHCP, `AddressDialog`
(`include/network/lan/address.rb`) offers to remove "the static default route" and, if accepted,
removes every default route. On SUSE the static gateway is global (`/etc/sysconfig/network/routes`);
on Debian it belongs to the profile (NetworkManager) or stanza (ifupdown) of another interface.
Fix: on Debian, only default routes without interface or on the edited interface are proposed and
removed; no question when there is none. SUSE behaviour unchanged. New test
`test/lan_address_include_test.rb` (5 examples), added to `network-test` (336 examples, 0 failures).
Packages `~deb12+4`: VM upgrade `+3` → `+4` all PASS (network unchanged), PC upgrade (profiles unchanged).

### Maintainer (2026-12-06, `~deb12+5`)
`Maintainer:` field and changelog signature: `Jarod Boulanger-Flémal <admin@oui6.be>` (was
`root@localhost`, reported by lintian). Rebuild `~deb12+5`: 336 rspec examples, 0 failures; VM upgrade
all PASS; PC upgrade with profiles unchanged.

### Date and time: systemd-timesyncd and timedatectl (2026-12-06, `~deb12+6`)
Two more modules: `yast2-ntp-client` and the time zone part of `yast2-country` (new packages
`yast2-ntp-client-deb12` and `yast2-country-deb12`, `debian12` branches). Rule followed: YaST adapts to
what a Debian 12 install already uses, it does not bring SUSE's tools along. So chrony, netconfig and
`/etc/sysconfig/clock` are replaced by systemd-timesyncd and timedatectl, which Debian installs and
enables by default.

NTP client (`src/yast-ntp-client`):
- New `CFA::TimesyncdConf` (`src/lib/cfa/timesyncd_conf.rb`), same interface as `CFA::ChronyConf`:
  the servers go to the drop-in `/etc/systemd/timesyncd.conf.d/50-yast.conf` (`NTP=`), removed when
  the list is emptied (timesyncd then uses Debian's `FallbackNTP`, `debian.pool.ntp.org`).
- Policy: "Dynamic" keeps the servers received by DHCP (dhclient hook of Debian's timesyncd,
  `/run/systemd/timesyncd.conf.d/01-dhclient.conf`); "Static" writes an empty `NTP=` first, which drops
  them. No netconfig, so the custom policy text is not offered.
- Service: `systemd-timesyncd`, switched with `timedatectl set-ntp` and enabled/disabled. The
  "synchronize without daemon" mode (`yast-timesync.timer`) is not offered and not installed.
- Server test and "synchronize now" used `chronyd -q`: replaced by a small SNTP client
  (`src/lib/y2ntp_client/sntp.rb`, RFC 4330), the clock is set with `date --set`.
- No `iburst`/`offline` options (timesyncd has none), no SLP discovery (yast2-slp is SUSE only;
  `SLPAPI` imported only when used).
- If chrony is installed (on Debian it replaces timesyncd), `Read` shows an error and stops: installing
  timesyncd would make apt remove it.
- yast-network: `Lan.dhcp_ntp_servers` reads the dhclient drop-in with ifupdown;
  `Y2Network::NtpServer.default_servers` returns `N.debian.pool.ntp.org` (and `Product`, missing
  `InstURL` on Debian, is imported only when used). yast2: `PackageSystem` maps `chrony` →
  `systemd-timesyncd`.

Time zone (`src/yast-country/timezone`): `Set` and `Save` run `timedatectl set-timezone` and
`timedatectl set-local-rtc` (only when `/etc/adjtime` changes); no `zic`, no `/etc/sysconfig/clock`,
no dracut. Leaving the "Change Date and Time" dialog with a manual time stops the synchronization
(`timedatectl set-ntp false`), otherwise timesyncd would set the clock back. The language and
keyboard parts of yast2-country are not packaged.

Found by the scenarios on the VM (`scripts/19-time-scenarios.rb`) and fixed:
- `timedatectl` writes a relative link (`/etc/localtime -> ../usr/share/zoneinfo/…`): `Read` did not
  recognize it and found no time zone.
- `/etc/adjtime` changed by timedatectl was not seen: the `.etc.adjtime` agent keeps the first content
  it read; on Debian the file is read with `.target.string`.
- `hwclock --set --date="12/6/2026 18:52:42"`: util-linux 2.38 refuses this format ("invalid date"), so
  setting the time by hand left the hardware clock unchanged; on Debian YaST gives an ISO date.
- Debian 12's systemd does not write `/etc/timezone`, but Debian's tzdata (`dpkg-reconfigure tzdata`)
  still keeps the zone name there and some programs read it: it stayed `Europe/Brussels` after
  choosing `Europe/Paris` (found on the PC). YaST writes it after `timedatectl set-timezone` when the
  file exists, as tzdata's postinst does; `/etc/localtime` stays the reference.

Tests: `build.sh time-test` (211 + 96 rspec examples, 0 failures; `test/ntp_client_test.rb` left out:
its chrony fixture uses `iburst`, which the chrony lens of Debian's augeas 1.14 rejects).
`scripts/19-time-scenarios.rb` on the VM, all PASS: servers, static policy, server test (pool,
unreachable address, unknown name), manual mode, sync once after a clock one hour wrong, start on boot,
time zone change and back, hardware clock in local time and back, date and time set by hand (system and
hardware clocks), then the saved state restored. The `yast2 ntp-client` and `yast2 timezone` screens
were driven in tmux.

### Builds on GitHub Actions (2026-12-06)
`.github/workflows/build.yml` builds every package in a clean `debian:12` container from GitHub only:
this repository, then `scripts/00-fetch-sources.sh` (YaST sources at the pinned commits), then
`build.sh` (all steps, rspec tests, `check`). On a `deb12-N` tag, each `.deb` gets a build provenance
attestation (Sigstore, `gh attestation verify`) and a draft release is created; it is published by
hand. Changes needed for a build from scratch, checked in a clean local container first:
- `build.sh`: `WORK` can be set (the checkout); gems installed at fixed versions (cfa 1.0.2,
  cheetah 1.0.0, abstract_method 1.2.1, yast-rake 0.2.52, packaging_rake_tasks 1.5.4);
  `SOURCE_DATE_EPOCH` = commit time for the changelog dates.
- autotools: generated files touched in order after `autoreconf`. Otherwise make may run the autotools
  again, and the `ACLOCAL_AMFLAGS` of yast-devtools (`$(if test -d …)`, shell syntax in a make
  variable) stops make. The old local container never hit it (files generated on 2026-12-02).
- New step `check`: lintian (fails on any tag not listed in `LINTIAN_ACCEPTED`), no CRLF line
  endings, version suffix, `SHA256SUMS`. It found a missing `ruby` dependency of
  `yast2-devtools-deb12` (Ruby scripts), added.
- Clones without CRLF conversion (`core.autocrlf=false`): with Git for Windows, the `+6` packages
  built from the new yast-country and yast-ntp-client clones first had 99 files with CRLF endings.

### Reproducible builds, installation test (2026-12-06)
- `deb12-6` is reproducible: the two GitHub runs of commit `c6d1a26` (push on main, tag) and a rebuild
  on the local PC from GitHub only (`scripts/20-rebuild-release.sh deb12-6`, other folder, other
  machine) gave the same 15 files, byte for byte. Nothing had to be changed: fixed `SOURCE_DATE_EPOCH`
  (commit time), `gzip -n`, fixed gem versions, same Debian 12 image.
- Workflow: actions pinned by commit SHA and the `debian:12` image by digest (12.15); Dependabot keeps the actions up to date, the image digest is
  updated by hand. New jobs required before a release: `install-test` (`scripts/21-install-test.sh`:
  apt installs the packages on a fresh Debian 12 with their dependencies, `yast lan/dns/routing/timezone`
  on the command line, the `yast2 lan`, `yast2 ntp-client` and `yast2 timezone` screens in tmux, YaST
  installs the missing systemd-timesyncd with apt, then `apt purge` leaves no file) and `reproducible`
  (second build from a new clone, compared with the first one).
- `build.sh check` also writes `logs/build-env.txt` (Debian packages of the build container and gem
  versions), attached to the releases as `BUILDENV.txt` with `MANIFEST.txt`.

### Desktop menu entries: pkexec (2026-12-12, `~deb12+8`)
The SUSE menu entries start the modules with `Exec=xdg-su -c "/sbin/yast2 <module>"`. Debian 12 has
no `xdg-su` (not in its `xdg-utils`), so the entries did nothing when clicked; `yast`/`yast2` as root
in a terminal worked. Only the ncurses interface is built, so the entries also need a terminal.
- `build.sh` (`fix_desktop_entries`, called by `make_deb` for every package): each module entry
  (`/usr/share/applications/YaST2/*.desktop` with `X-SuSE-YaST-Call`) gets
  `Exec=pkexec /usr/sbin/yast2 <module>` and `Terminal=true`; `X-KDE-SubstituteUID` (KDE's own su,
  log files entry) is removed. The build fails on any other `Exec` form. Group entries (`groups/`,
  `OnlyShowIn=X-SuSE-YaST`) are not in the menus and stay as they are.
- `yast2-deb12` ships the polkit action `org.opensuse.yast.pkexec.yast2`
  (`/usr/share/polkit-1/actions/`, `exec.path` = `/usr/sbin/yast2`, `auth_admin` every time: root, or
  a member of the `sudo` group with Debian's polkit rules), and **Recommends** `pkexec` (a server where
  YaST is only run as root does not need it).
- pkexec keeps `TERM` and the locale and drops `DISPLAY`: `yast2` starts in ncurses in the terminal.
- Checked on the VM (KDE Plasma 5.27, `polkit-kde-agent-1`): `kioclient5 exec` (Plasma's launcher) and
  `gtk-launch` (GLib, used by GNOME) open Konsole with `pkexec /usr/sbin/yast2 <module>` and the
  "Authentication is required to run the YaST system administration tool" dialog. After authentication
  (checked as root, which pkexec does not prompt), the 7 entries open their screens: lan, host,
  timezone, ntp-client, journal, view_anymsg, services-manager.
- `scripts/21-install-test.sh` checks the `Exec`/`Terminal` lines of every entry and the polkit
  action (28 checks).

### Language and keyboard: locales and keyboard-configuration (2026-12-12, `~deb12+9`)
yast-country (`debian12` branch), the rest of the package after the time zone:
- **Language**: `Language.rb` reads `/etc/default/locale` directly (no ruby-dbus) and takes the
  installed languages from the UTF-8 locales of `/etc/locale.gen`. The list of languages is every UTF-8
  locale of `/usr/share/i18n/SUPPORTED` (318), not only the ~60 files of YaST: the YaST entries keep
  their translated names, the others get theirs from the glibc locale definition (`language`,
  `territory`, `lang_name`, `country_name`) and their time zone from `/usr/share/zoneinfo/zone.tab`;
  the text mode shows the native name in ASCII (`French (Belgium) - Francais (Belgique)`, accents
  removed, as YaST's own `Francais`), and a name only once when both are the same (`Japanese`,
  `Russian`, not `Japanese - Japanese`); old tzdata names of the YaST data (`US/Eastern` for
  `en_US`, `Asia/Tel_Aviv`) are links in `/usr/share/zoneinfo`: `Timezone.GetTimezoneForLanguage`
  gives the zone they point to when YaST knows it (the screen showed `Adapt Time Zone to  / US/Eastern`,
  now `USA / Eastern (New York)`);
  the exact glibc name is written (`ca_ES.UTF-8@valencia`, `aa_ER@saaho`); `Save` generates the locales of the
  primary and secondary languages (`y2country/debian_locales.rb`: uncomment or append in
  `/etc/locale.gen`, `locale-gen`), comments out the removed secondary ones (never the previous primary,
  never a non-UTF-8 locale), then `localectl set-locale` (Debian: `/etc/default/locale`),
  `LANGUAGE` updated with `LANG`. No language packages: `PackagesModified` is false, `select_language`
  does not load the libzypp modules (Pkg, PackageSlideShow, SlideShow, PackagesUI).
- **Keyboard**: `y2keyboard/debian_xkb.rb` converts the YaST codes (named after XKB: `ch-fr`) to XKB
  layout and variant, checked against `evdev.lst`; a few exceptions (`arabic` → `ara`, `fi-kotoistus` →
  `fi`…). Every other XKB layout and variant of `evdev.lst` is added to the list (`Keyboards.all_keyboards`,
  578 in all): code and alias `layout[-variant]` (`be-oss`), name from XKB, translated with the
  `xkeyboard-config` messages of xkb-data. `DebianStrategy` writes with `localectl --no-convert set-x11-keymap` (Debian's localed writes
  `/etc/default/keyboard`; `--no-convert` avoids an `/etc/vconsole.conf` Debian does not use), keeps
  the model and the options, puts `us` first + Alt+Shift for non-Latin layouts (`us,ru`, as the Debian installer) (the list of keyboard-configuration), and reloads the console with
  `keyboard-setup.service`. Open X sessions change at once: `udevadm trigger --subsystem-match=input
  --action=change` (`keyboard(5)`), then `setxkbmap -option '' -model … -layout …` on each display of
  `/tmp/.X11-unix` with the `-auth` file of the X server (udev drops empty values, so Xorg would keep
  the variant and options of the previous layout: `ch(fr)` after switching to `be`). Xorg handles the
  udev events a moment after `udevadm settle` and recreates the keyboards with the variant and options
  of the last keymap, undoing `setxkbmap` (`us,ru` → `be` left `variant ,` and `grp:alt_shift_toggle`
  on the PC): YaST waits for `udevadm settle`, reads the result back with `setxkbmap -query` one
  second later and sets it again until it holds (4 tries). Wayland sessions
  keep their own setting. The keyboard suggested for a language ("adapt the keyboard" of the language
  screen) is the one of the Debian installer: `Keyboard.GetKeyboardForLanguage` reads the
  `case "$locale"` table of `/var/lib/dpkg/info/keyboard-configuration.config` (`*_BE*` → `be`)
  before the YaST suggestions, which gave French for `fr_BE`. The preview while choosing compiles the keymap with `ckbcomp | loadkeys`.
- **Console**: `Console.Save` does nothing on Debian (console-setup picks the font); no `kbd` service
  restart.
- Package `yast2-country-deb12` now ships everything but the Perl YaPI module; depends on `locales`,
  `keyboard-configuration`, `console-setup`, `xkb-data`.
- Tests: `build.sh language-test` (239 examples, Debian ones tagged `debian: true`); one SUSE example is
  left out, it compares the YaST keyboards with Debian's older `kbd-model-map`, unused on Debian.
- VM: `scripts/22-language-keyboard-scenarios.sh`, 45 checks (one is `russian` → `belgian` in an open X
  session), restores the original files and the X session.

### Services Manager: systemd (2026-12-12, `~deb12+8`)
- New package `yast2-services-manager-deb12` from yast-services-manager (`SLE-15-SP6`, used unchanged): it
  only talks to systemd, through `systemctl` and the `Yast2::Systemd` classes of yast2. Depends on
  `yast2-journal-deb12` for its "Show Log" button. 218 rspec examples (`build.sh services-manager-test`).
- Checked on the VM with a throw-away unit: Start, Stop, start mode On Boot / Manually, Apply, details, log.
- On the PC (2026-12-13), "On Demand" was missing for a service with a socket: yast2's
  `Yast2::Systemd::SocketFinder` matched unit names with `\w+`, so every socket with a dash in its name
  (`systemd-networkd.socket`, `zz-yast-sock.socket`) was ignored; only one-word names (`ssh`, `cups`) got
  "On Demand". The names are now matched with dashes; template sockets (`foo@.socket`) are left out,
  `systemctl show` refuses them and the whole map would be lost (yast-yast2 `debian12`). Checked: On
  Demand chosen in the screen enables the socket and disables the service; "Start" then starts the
  socket and the first connection starts the service.
- `scripts/21-install-test.sh` opens it too. In a plain container systemd is not running: the list is empty
  there, so the install test checks the services list only when `/run/systemd/system` exists.
- Speed (2026-12-13): the screen took 39 s to open on the PC (130 services, 78 targets). yast2 read the
  services with one `systemctl show` for all of them, but that call failed on the "●" that
  `systemctl list-units` puts before not-found units (and on an empty name), and every service was then
  read alone; each also asked `systemctl is-enabled` when its UnitFileState was not enabled/disabled, and
  the targets were read one by one (`show` + `is-enabled` each), twice. About 50 ms per call. Now
  (`Yast2::Systemd::Unit.read_many`, yast-yast2 `debian12`): one `systemctl show` for all the services and
  one for all the targets; names systemd refuses are left out (they are not found one by one either),
  names are quoted for the shell (instance names hold `\x2d`); `is-enabled` is taken from UnitFileState
  when it gives the same answer (static, alias, indirect, masked...: only SysV scripts, "generated",
  differ) and asked in one call for the others. Guards: the answer is used only if it has one block per
  name and each block's `Names=` holds the name asked; otherwise, or if `systemctl` fails, the units are
  read one by one as before. Checked on the PC: same 130 services and 78 targets with the same states
  (the 3 `blockdev@…\x2d….target` instances excepted: the old code lost the backslashes and read a
  unit that does not exist); services read in 5.5 s instead of 20 s, screen in 18 s instead of 39 s. The
  rest is systemd: `systemctl list-unit-files` alone takes 2.5 s on this PC.

### System log: systemd journal (2026-12-12, `~deb12+7`)
The control center entry "System Log" opened `yast2 view_anymsg /var/log/messages`. Debian 12 has no
syslog daemon by default (rsyslog is optional), so the file does not exist; YaST then offered to install
`yast2-journal`, and apt failed: `E: Unable to locate package yast2-journal`.
- New package `yast2-journal-deb12` from yast-journal (`SLE-15-SP6`, used unchanged: it only runs
  `journalctl`, Debian's default too). Checked: `journalctl --list-boots --quiet` has no header line on
  systemd 252, so the boots are parsed as on SUSE; 63 rspec examples (`build.sh journal-test`).
- yast2: `PackageSystem` maps `yast2-journal` → `yast2-journal-deb12`; `view_anymsg` offers Debian's log
  files (`/var/log/dpkg.log`, `/var/log/apt/history.log`, `/var/log/YaST2/y2log`, `/var/log/syslog` only
  if rsyslog writes it) instead of `/var/log/boot.log` and `/var/log/messages`.
- Search speed (2026-12-13, yast-journal `debian12`): each typed letter formatted all the entries again
  (time, source, message) and compiled the search once per field of each entry: about 1.2 s per letter
  for 7,000 entries on the PC. The visible fields are now computed once per query (again after a new
  filter or Refresh) and the search compiled once: 17 letters in 1.9 s instead of 19.5 s, same entries.
- Found on the PC (2026-12-13): `/var/lib/YaST2/filenames`, written once by an older version from SUSE's
  list, still had `*/var/log/messages` as the default, so "Log Files" opened on "File not found." and
  asked to start the journal. On Debian the listed files that do not exist are left out, and a missing
  default is replaced by the first log with content (`/var/log/boot.log` exists but is empty).
- Desktop entry of the file viewer: "Log Files", without the `/var/log/messages` argument; the journal
  module provides the system log entry ("Systemd Journal").
- `scripts/21-install-test.sh` also opens `yast2 journal` and `yast2 view_anymsg` (22 checks).

### Storage: the Partitioner (2026-12-13, `~deb12+14`)
`yast2 partitioner` (also `yast2 storage`, `yast2 disk`) in ncurses, with the Y2Storage library that
yast-network and the time zone module use.
- Sources: `libstorage-ng` (no `SLE-15-SP6` branch upstream, only `master` after SP4: tag `4.5.219`,
  2024-08-01, the last one before the final state of yast-storage-ng `SLE-15-SP6`, 4.6.18) and
  `yast-storage-ng` (`SLE-15-SP6`), each with a `debian12` branch.
- Later upstream fixes taken into libstorage-ng `debian12` (cherry-picked from `master`, internal code
  only: the Ruby API used by yast-storage-ng 4.6.18 does not change): optimal I/O size in the size of
  LUKS and RAID devices (bsc#1236687), check after creating a named MD RAID, sysfs name of numeric
  named MD RAIDs (bsc#1246331), `nvme --output-format` (bsc#1247053), encryption names with spaces in
  crypttab (bsc#1247173), `udevadm settle` before removing an encryption layer (bsc#1279918). Not
  taken: the LVM devices-file handling (bsc#1246066, needs other changes of `master`). The
  `SLE-15-SP7` branch of yast-storage-ng only adds s390 pervasive encryption (newer libstorage-ng API).
- Packages: `libstorage-ng-deb12` (C++ library, headers, Ruby module `storage.so`, `udev-filters.json`,
  the `probe`/`display` tools; no Python module, no API docs, no translations) and
  `yast2-storage-ng-deb12`. Steps `libstorage`, `storage-ng`, `storage-ng-test` of `build.sh`; their
  build dependencies are installed by the step (`swig`, `libxml2-dev`, `libjson-c-dev`, `python3-dev`
  — configure checks it —, `ruby-test-unit`, `ruby-dbus`, `lsscsi`, locale `en_US.UTF-8` for the tests).
- Build: `libstorage-ng` is autotools; the version is `git describe` of the `debian12` branch (upstream
  writes `VERSION` with its git2log). Debian keeps `ruby/config.h` in the multiarch folder: `configure`
  gets `CPPFLAGS=-I<rubyarchhdrdir>`.
- The tool paths of libstorage-ng (`/sbin/…`) work as they are on Debian 12 (merged `/usr`). Runtime
  dependencies: parted, fdisk (sfdisk), lsscsi, util-linux, udev, dmsetup, e2fsprogs. The tools of a
  feature (lvm2, mdadm, cryptsetup, xfsprogs, btrfs-progs…) are installed by YaST through apt when
  the feature is used, as on SUSE.

**libstorage-ng `debian12`** — Debian 12 has parted 3.5. libstorage-ng already adapts to upstream
parted, but without the `type` command (parted 3.6) or SUSE's patches it could only set the partition
ids parted knows as flags:
- `sfdisk --part-type` (util-linux) sets the other ids: hex byte on MS-DOS, type GUID on GPT (swap on
  MS-DOS, NTFS, FAT32, Linux home…). Before, 4062 rspec examples of yast-storage-ng failed on
  `Partition#id=` and a swap partition on MS-DOS could not be created.
- The JSON of parted 3.5 has no `type-id` for MS-DOS partitions: every partition without a flag
  (extended, NTFS, FAT…) was read as Linux. `sfdisk --json` now gives the real type byte when probing.
- `/etc/mdadm/mdadm.conf` instead of SUSE's `/etc/mdadm.conf` (Debian's mdadm and its initramfs hook
  read the former; the RAID was written to a file Debian ignores). The `ARRAY` line is added to the
  Debian file, its other lines are kept.
- bcache: libstorage-ng calls the `bcache` command of bcache-tools 1.1 (SUSE); Debian 12 has
  bcache-tools 1.0.8, with only `make-bcache` and `bcache-super-show`. When `/usr/sbin/bcache` is
  missing, `make-bcache -B|-C` creates the devices and the rest goes through the kernel's sysfs
  interface, as the `bcache` command does: `/sys/fs/bcache/register`, `…/bcache/cache_mode`,
  `attach`, `detach`, `stop`, `/sys/fs/bcache/<set>/unregister` (`storage/Devices/BcacheTools.h`).
- Resize: in script mode upstream parted 3.5 refuses to shrink a partition ("Shrinking a partition
  can cause data loss, are you sure you want to continue?") and, without SUSE's `--ignore-busy`, to
  resize a mounted one ("Partition … is being used"). `resizepart` then runs with parted's
  `---pretend-input-tty` and the answers "Yes" on stdin (`LC_ALL=C`); parted tells the kernel the new
  size as usual (checked on mounted partitions).
- Tool paths: btrfs-progs and efibootmgr install their programs in `/bin` on Debian (SUSE: `/sbin`,
  `/usr/sbin`): `BTRFS_BIN` and `EFIBOOTMGR_BIN` are `/usr/bin/…` (creating a subvolume failed with
  "Command not found"). All the other paths of `StorageDefines.h` were checked with `apt-file`: only
  `/` against `/usr` differences, which merged `/usr` covers (bcachefs and the s390 tools are not in
  Debian).
- btrfs-progs 6.2 (Debian 12) aborts on `btrfs --format json qgroup show` ("INTERNAL ERROR: unknown
  unit base"); upstream assumed it fixed in 6.2. With quotas on, probing failed and the Partitioner
  closed ("Devicegraph contains errors"). JSON is used from 6.3 on, the text output before.
- Unit tests (`build.sh libstorage-test`): `/etc/mdadm/mdadm.conf` in the mockups, ids set through
  sfdisk with an old parted. Expected failures: `systemcmd` (dash reports a crashed command as 139)
  and `humanstring` (French units come from the translations, not shipped). 264 of 266 pass.

**yast-storage-ng `debian12`**:
- Package names of the storage features (`storage_feature.rb`): `btrfsprogs` → `btrfs-progs`,
  `device-mapper` → `dmsetup`, `nilfs-utils` → `nilfs-tools`, `nfs-client` → `nfs-common`, `reiserfs` →
  `reiserfsprogs`, `ntfsprogs` (part of `ntfs-3g`) dropped; snapshots need no package (SUSE's snapper
  setup is only offered during an installation).
- `disk_analyzer.rb` required `y2packager/repository`, which needs `InstURL` of yast2-packager (not
  ported): `require "y2storage"` failed on the VM (in the tests the module is mocked). It is loaded
  only when present; otherwise `Y2Storage::AptRepositories` gives the devices of the local apt
  sources (`file:`/`copy:` folders and the `cdrom:` disc, one-line and deb822 formats, devices found
  with `findmnt`, mounted or in fstab), which the guided proposal keeps out of the candidate disks,
  as SUSE does for `hd:` and `dvd:` repositories.
- Missing tools of the storage hardware (`Y2Storage::MissingStorageTools`, before each probing of
  the Partitioner, not the read-only one of other modules): SUSE's installer puts multipath-tools,
  dmraid, mdadm or bcache-tools on the system when the hardware needs them; on Debian they are
  optional and without them libstorage-ng silently sees nothing. YaST now looks at what the kernel
  sees — disks with the same WWID in sysfs (several paths), blkid signatures of BIOS RAID (dmraid),
  Linux/Intel/DDF RAID (mdadm) and bcache — and shows SUSE's window "The following package needs to
  be installed to fully analyze the system"; after apt the devices are set up as the Debian packages
  do at boot (`multipath`, `dmraid -ay`, `mdadm --assemble --scan`, bcache registration).
- Tests: package names, and the partitions of device-mapper devices (multipath, BIOS RAID) are named
  `<name>pN` by libstorage-ng outside SUSE (`<name>-partN` on SUSE).
- The SUSE fillup templates (`/etc/sysconfig/storage`) are not packaged: without the file, the defaults
  apply (mount by UUID, as Debian's installer does).

Checks: rspec 9687 examples, 0 failures at the first milestone (`build.sh storage-ng-test`). On the VM (3 spare 2 GiB disks
sdb–sdd, system disk sda never touched), real state checked each time with `lsblk`, `blkid`,
`parted`/`sfdisk -l`, `/proc/mdstat`, `pvs`/`vgs`/`lvs`, `/etc/fstab`, `/etc/crypttab`,
`/etc/mdadm/mdadm.conf`:
- the Partitioner lists sda (MS-DOS: ext4 `/`, extended, swap), sdb–sdd, RAID and LVM;
- in the ncurses screens: GPT created on sdb, ext4 partition mounted on `/mnt/ytest`; XFS partition:
  YaST asked to install `xfsprogs`, apt installed it, partition formatted and mounted; "Create New
  Partition Table" on sdc and sdd removed the RAID, the volume group and the encrypted volume above
  them (mounted devices unmounted first), and their lines in fstab and crypttab;
- through the Y2Storage API (`StorageManager#commit`, same path as the Partitioner, packages through
  `PackageHandler`): MS-DOS swap partition (type 82), RAID1 `md0` with ext4, LVM volume group with an
  LUKS2 logical volume (argon2id) and ext4; lvm2, mdadm and cryptsetup installed by apt;
- after a reboot: `md0` assembled and mounted, swaps on, the LUKS volume (`noauto` in crypttab and
  fstab) left closed.
- yast-network (`filesystem_in_network?("/")`) and the time zone (`windows_system?`) now get their
  answer from the real library.
- bcache (`~deb12+14`): RAID, LVM and LUKS removed from sdc/sdd, cache set on sdc1, `/dev/bcache0`
  on sdd1 in writeback with ext4 on `/mnt/ybcache` (bcache-tools installed by apt): `cache_mode`
  `[writeback]`, set in `/sys/fs/bcache`, mounted, fstab line; the `ARRAY` line left mdadm.conf and
  the crypttab line was removed.
- Resize and Btrfs in the ncurses screens (2026-12-20), data checked with a checksum or a witness file:
  ext4 `/mnt/ytest` shrunk from 1 GiB to 600 MiB (unmounted from the "currently mounted" window,
  `resize2fs` then `parted resizepart`, mounted again) and grown back to the maximum while mounted;
  Btrfs on a new 1 GiB partition `/mnt/ybtrfs` (btrfs-progs installed by apt), subvolumes `data` and
  `vm` (noCoW: attribute `C`), quotas enabled and `vm` limited to 300 MiB (qgroup limit, a 400 MiB
  write stops at 300 MiB), grown to 1.5 GiB and shrunk to 800 MiB while mounted (`btrfs filesystem
  resize`, `btrfs scrub`: no errors); XFS `/mnt/yxfs2` (500 MiB) grown to 1 GiB while mounted
  (`xfs_growfs`), its minimum size is its current size (XFS cannot shrink). "Enable Snapshots"
  (snapper) is only offered during an installation, as on SUSE.
- Missing tool window: bcache stopped and unregistered, bcache-tools purged, `yast2 partitioner`
  shows "The following package needs to be installed…: bcache-tools"; Install → apt, devices
  registered, the Partitioner lists `bcache0` (sdc1 "Bcache caching", sdd1 "Backing of bcache0").

Limits: `update-initramfs` is not run after a RAID change (needed only for a RAID used at boot);
NFS in the Partitioner needs yast2-nfs-client (not ported); multipath, DM RAID, iSCSI/FCoE, s390 DASD
not tested on hardware (the missing tool check is covered by rspec). As on SUSE, deleting a closed
LUKS volume leaves the fstab line of the file system inside it (libstorage-ng cannot see it). `mdadm` pulls in an MTA (`exim4`) through its Recommends, as
`apt install mdadm` does.

### YaST libraries (autotools)
`y2tool get-lib` returns `lib` on Debian: the YaST libraries go to `/usr/lib`
(and `/usr/lib/YaST2/plugin`), not to the multiarch directory.

### Build differences (options)
- libyui, libyui-ncurses: `-DWERROR=OFF` (GCC 12 emits warnings that GCC 7 on SLE 15 does not),
  `-DBUILD_EXAMPLES=OFF`, `-DBUILD_DOC=OFF`.
- yast-core: `FlexLexer.h` is provided by `libfl-dev` on Debian (part of `flex` on SUSE).
- yast-ruby-bindings: `-DLIB=lib` (like the SUSE .spec), `-DCMAKE_SKIP_RPATH=1`, and
  `CMAKE_MODULE_PATH` pointing to `/usr/share/cmake/Modules` where devtools installs
  `FindYast.cmake` (that is SUSE's `CMAKE_ROOT`, not Debian's).
- Added repository: `yast-hardware-detection` (`.probe` agent, built against Debian's libhd).
