# Portage YaST (ncurses) sur Debian 12 — écarts avec SUSE

Référence upstream : branche `SLE-15-SP6` (voir `src/MANIFEST.txt` pour les commits exacts).

| Composant            | Version upstream | Commit  |
|----------------------|------------------|---------|
| libyui               | 4.6.4 (SO 16)    | 78f246a |
| yast-core            | 4.6.0            | e9f082f |
| yast-devtools        | 4.6.1            | 60e368e |
| yast-ycp-ui-bindings | 4.6.0            | b996152 |
| yast-ruby-bindings   | 4.6.2            | 59de3b7 |
| yast-yast2           | 4.6.9            | 8cf46b1 |
| yast-network         | 4.6.11           | f8d210e |

## Étape 1 — état des lieux (Debian 12.15, x86_64)

### Disponible dans Debian 12
- Ruby 3.1, rake, bundler, ruby-rspec, ruby-nokogiri, ruby-simpleidn, ruby-augeas,
  ruby-fast-gettext 2.0.3 (yast-ruby-bindings exige `< 3.0` : OK), ruby-gettext
- augeas 1.14 (lenses, tools, libaugeas-dev)
- **hwinfo / libhd-dev 21.82** : la vraie bibliothèque de détection SUSE est packagée
  → on peut compiler `yast-hardware-detection` (agent SCR `.probe`) au lieu de le stubber.
- Chaîne de build : cmake 3.25, g++ 12, autotools, flex, bison, boost 1.74, ncurses 6.4, doxygen
- Réseau : ifupdown 0.8.41, iproute2, isc-dhcp-client, vlan, bridge-utils, ifenslave, resolvconf

### Absent de Debian 12 → à compiler ou installer en gem
- **libyui** (tous les paquets) : absent de bookworm → compilé depuis les sources SUSE
  (pas de conflit de version possible avec un paquet Debian).
- Gems : `cfa` (>= 0.6.4), `cheetah`, `abstract_method`, `yast-rake`, `packaging_rake_tasks`.

### Hors périmètre (non compilés)
- libyui-qt*, libyui-*-pkg (libzypp), libyui-rest-api, libyui-bindings.

### Dépendances SUSE de yast-network et traitement prévu
| Dépendance SUSE              | Usage dans yast-network                         | Traitement prévu |
|------------------------------|-------------------------------------------------|------------------|
| yast2-pkg-bindings (`Pkg`)   | aucun appel direct ; via `Package.*` (yast2)    | `PackageSystem` réimplémenté sur dpkg/apt |
| `Package.Installed/InstallAll/Install` | 15 appels                              | idem |
| yast2-hardware-detection     | `.probe.netcard/.modem/.isdn/.dsl`              | compilé contre libhd Debian |
| yast2-storage-ng (`Y2Storage`) | 3 appels (racine réseau iSCSI/NFS, wicked)    | stub : « pas de racine réseau » |
| yast2-proxy (`Proxy`)        | 1 import (`install_inf_convertor`, installation) | stub |
| yast2-packager               | proposition de paquets en installation          | stub |
| yast2-perl-bindings          | yast2 : MailTable, DnsServerAPI, SLPAPI (.pm)   | non requis par yast-network → non installé |
| yast2-xml                    | AutoYaST                                        | non requis en mode ncurses |
| wicked (146), netconfig (20), sysconfig (101), HOSTNAME (54) | backends/IO   | backend `ifupdown` (étape 4) |

## Étape 2 — socle

### Choix d'installation
- Préfixe **`/usr`** (YaST code en dur `/usr/lib/YaST2`, `/usr/share/YaST2`…).
- Chaque composant est emballé par `build.sh` en `.deb` (`dpkg-deb`) nommé `<composant>-deb12`,
  version `<upstream>~deb12+1`. Un seul paquet par composant (bibliothèque + en-têtes),
  contrairement au découpage SUSE `-devel`.
- Dépendances calculées par `dpkg-shlibdeps` ; fichier `shlibs` et trigger `ldconfig` générés.
- Bibliothèques CMake installées dans le répertoire multiarch Debian
  (`/usr/lib/x86_64-linux-gnu`, plugins libyui dans `.../yui/`) au lieu de `/usr/lib64` (SUSE).
- Gems absentes de Debian (`cfa`, `cheetah`, `abstract_method`, `yast-rake`,
  `packaging_rake_tasks`) : `gem install` système dans le conteneur, versions relevées dans
  `logs/gems-versions.txt`. Les trois gems utilisées à l'exécution (`cfa`, `cheetah`,
  `abstract_method`) sont emballées par l'étape `gems` en `ruby-cfa-deb12`, `ruby-cheetah-deb12`,
  `ruby-abstract-method-deb12` (fichiers de `lib/` dans `vendor_ruby`, version écrite en dur à la place
  de la lecture du fichier `VERSION` de la gem, comme gem2deb) ; `yast2-deb12` en dépend.

### Patchs source (branche `debian12` de chaque dépôt)
| Dépôt         | Commit  | Écart |
|---------------|---------|-------|
| yast-devtools | 84670e0 | `AX_CHECK_DOCBOOK` cherche aussi `/usr/share/xml/docbook/stylesheet/docbook-xsl` (chemin Debian) |
| yast-yast2    | e0f2312 | `PackageSystem` réécrit sur dpkg-query / apt-cache / apt-get, table `DEBIAN_NAMES` (noms SUSE → Debian) ; nouveau module `Pkg` de remplacement (avertissement + valeur vide pour tout appel) |
| yast-yast2    | f0a7e7e | `yast2-funcs` : plugins libyui cherchés aussi dans `/usr/lib/<triplet>/yui` |
| yast-network  | 855a61a, 380c2e9 | `ag_udev_persistent` sans `YaPI` (yast2-perl-bindings non porté) : `_()` de repli, messages d'erreur non traduits |
| yast-ruby-bindings | f8f0d2a | `FindRuby.cmake` : nom de bibliothèque `RUBY_SO_NAME` (`ruby-3.1`) et en-têtes `rubyarchhdrdir` (multiarch Debian) |

Les sources sont modifiées directement quand c'est la solution la plus propre ;
les outils SUSE sont remplacés par leurs équivalents Debian (apt/dpkg…) plutôt que portés.

### Gestion des paquets (remplace libzypp / yast2-pkg-bindings)
- `Package` / `PackageSystem` : API inchangée, implémentation dpkg/apt.
  - `Installed` : paquet installé (`dpkg-query`) ou fourni par un paquet installé (`Provides`).
  - `Available` : candidat `apt-cache policy` ou paquet virtuel (`Reverse Provides`).
  - `DoInstallAndRemove` : `apt-get -y install/remove` (Recommends inclus, comme SUSE),
    `apt-get update` si un paquet n'a pas de candidat ; sortie dans le y2log.
  - Noms SUSE traduits (`NetworkManager` → `network-manager`, `wpa_supplicant` → `wpasupplicant`…) ;
    `wicked`, `sysconfig`, `ndiswrapper` → pas d'équivalent (jamais installés).
  - `InstallKernel` : toujours vrai (modules fournis par `linux-image-*`).
  - Limites : pas d'acceptation de licences, pas de sélecteur de paquets, pas de `--root`
    (`Installation.destdir` ignoré).
- `Pkg` : module de remplacement ; tout appel est journalisé (warning) et renvoie
  `[]`, `{}`, `true`, `false` ou `nil` selon la fonction. Les fonctions qui en dépendent
  vraiment (dépôts, produits, patchs) ne fonctionnent pas.

### Stockage (remplace yast2-storage-ng)
`compat/y2storage/lib/y2storage.rb` → paquet `yast2-storage-compat-deb12`.
Seul `StorageManager.instance.staging.filesystem_in_network?(mp)` est fourni, implémenté
avec `findmnt` (NFS, CIFS, Ceph…) et `lsblk -s -o TRAN` (iSCSI, FCoE).

### Modules SUSE absents, non stubbés (chargés seulement hors du mode normal)
- `AutoInstall` (AutoYaST), `Proxy` (conversion install.inf), `Packages` (yast2-packager, VNC distant).

### Étape 3 — `yast2 lan` démarre en ncurses (2026-12-02)
Erreurs restantes dans le y2log, attendues tant que le backend ifupdown n'existe pas :
- backend wicked par défaut : `/usr/sbin/wicked`, `/etc/sysconfig/network/{config,dhcp,routes}` absents ;
- `/usr/bin/systemctl` absent dans le conteneur Docker (présent sur un vrai Debian 12) ;
- `/etc/YaST2/ProductFeatures` absent (fichier écrit par l'installeur SUSE ; valeurs par défaut utilisées) ;
- agent `.etc.install_inf` absent (fourni par yast2-installation ; inutile hors installation) ;
- `lan.desktop` introuvable : le fichier s'appelle `org.opensuse.yast.LAN.desktop` (sans effet).

### Étape 4a — backend ifupdown : lecture
Nouveau code dans yast-network, `src/lib/y2network/ifupdown/` (calqué sur `wicked/`) :

| Fichier | Rôle |
|---------|------|
| `interfaces_file.rb` | analyseur interfaces(5) : `iface`, `auto`/`allow-auto`, `allow-hotplug`, `allow-*`, `source` (globs), `source-directory` (noms `^[a-zA-Z0-9_-]+$`), continuations `\`, protection contre les boucles ; chaque bloc garde fichier et ligne (pour l'écriture) |
| `connection_configs_reader.rb` | blocs → `ConnectionConfig` : Ethernet, Bridge, Bonding, VLAN, Wireless (+ type matériel détecté) |
| `routes_reader.rb` | `gateway` → route par défaut ; `up`/`post-up` `ip route add|replace …` et `route add …` |
| `dns_reader.rb` | `dns-nameservers`/`dns-search` (resolvconf) + `/etc/resolv.conf` ; politique `static`/`resolvconf`/`systemd-resolved` selon le lien de `/etc/resolv.conf` |
| `hostname_reader.rb` | `/etc/hostname` + `hostname` ; pas d'install.inf ; `dhcp_hostname` = `:none` |
| `interfaces_reader.rb` | détection matérielle de wicked, sans `wicked firmware interfaces` |
| `config_reader.rb` | assemble le tout ; hérite du lecteur wicked (interfaces manquantes, sysctl) |
| `config_writer.rb` | **provisoire** : n'écrit rien, signale une erreur |
| `backends/ifupdown.rb` | backend `:ifupdown` (paquet `ifupdown`) |

Correspondances ifupdown → modèle YaST :
- `auto` → startmode `auto` ; `allow-hotplug` → `hotplug` ; aucun → `manual`.
- méthodes `inet`/`inet6` combinées : static (l'un des deux) → `static` ; dhcp + dhcp/auto → `dhcp` ;
  dhcp seul → `dhcp4` ; inet6 dhcp/auto seul → `dhcp6` (SLAAC assimilé à dhcp6) ; `ipv4ll` → `autoip` ;
  `manual` → `none`.
- 1ʳᵉ adresse statique (inet de l'interface) = adresse principale ; les autres (inet6, `eth0:N`,
  lignes `address` répétées) = alias `_1`, `_2`… (`label` = suffixe `N` des alias `eth0:N`).
- `address` sans préfixe ni `netmask` → /32 (/128 en IPv6), comme ifupdown.
- `hwaddress [ether] MAC` → `lladdress` ; `mtu` ; `description`.
- bridge : `bridge_ports` (`none` → aucun), `bridge_stp`, `bridge_fd`.
- bond : `bond-slaves` (ou, si `none`, les interfaces avec `bond-master`) ; autres `bond-*` →
  options du pilote (`bond-xmit-hash-policy` → `xmit_hash_policy=`).
- VLAN : `vlan-raw-device`, sinon nom `eth0.100` / `vlan100`.
- Wi-Fi : `wpa-ssid`/`wireless-essid`, `wpa-psk` ; `wpa-conf` non lu (journalisé).

Changements dans le code existant :
- yast2 `NetworkService` : backend `:ifupdown` (service `networking`, paquet `ifupdown`), par défaut ;
  détection Debian sans alias `network.service` (NetworkManager si activé et qu'ifupdown ne configure
  que `lo`, sinon ifupdown s'il est installé) ; `ifupdown?` / `is_ifupdown`.
- yast-network `Config.system_source` : `:wicked` seulement si wicked est le backend, sinon `:ifupdown` ;
  utilisé par `Lan.read_config` et le client `routing` à la place de `:wicked` codé en dur.

Résultat (2026-12-02) : 52 tests rspec, 49 OK au premier passage (3 échecs dus au test lui-même,
corrigé) ; `yast2 lan` affiche toute la configuration de démonstration (bond, bridge, VLAN, alias, Wi-Fi).

Limites connues de la lecture :
- blocs `mapping` et directive `rename` ignorés (journalisés) ;
- commandes `up` autres que des routes ignorées (à conserver telles quelles à l'écriture) ;
- interfaces configurées par le firmware (iBFT) non détectées ;
- tables de routage multiples (`ip route add … table N`) lues dans la table principale (option conservée).

### Étape 4b — backend ifupdown : écriture
Nouveaux fichiers dans `src/lib/y2network/ifupdown/` :

| Fichier | Rôle |
|---------|------|
| `interfaces_file.rb` | chaque fichier est gardé en morceaux (texte brut, blocs `iface`, lignes `auto`/`allow-*`) ; seuls les morceaux modifiés sont régénérés, le reste (commentaires, blocs inconnus, `mapping`, mise en page) est réécrit à l'identique |
| `stanza_builder.rb` | connexion YaST → blocs `inet`/`inet6`/alias ; les options gérées sont remplacées en place (orthographe d'origine `bridge_ports`/`bridge-ports` conservée), les autres options gardées |
| `routes_writer.rb` | route par défaut → `gateway` du bloc statique ; autres routes → `up ip [-6] route add …` ; routes inchangées gardées telles quelles |
| `dns_writer.rb` | selon la politique lue : `/etc/resolv.conf`, options `dns-*` (resolvconf, ou `resolv.conf.d/base`), ou `/etc/systemd/resolved.conf.d/50-yast.conf` |
| `config_writer.rb` | orchestre l'écriture et l'application |

Ordre d'écriture (`ConfigWriter#write`) : pilotes et règles udev (écrivains génériques) → blocs des connexions → routes
→ DNS → `ifdown` des interfaces modifiées qui sont actives (`ifquery --state`), avec l'ancienne configuration encore
sur le disque → enregistrement des fichiers, `/etc/hostname`, `/etc/hosts` → `ifup` des interfaces modifiées qui
étaient actives, démarrées au boot (`auto`), ou `allow-hotplug` et présentes. `ifdown`/`ifup` sont sautés quand
`Lan.write_only` est vrai (installation, AutoYaST, tests).

Choix d'écriture :
- connexion inchangée (`==` avec l'ancienne) → aucun bloc touché ;
- nouvelle interface → `/etc/network/interfaces.d/<nom>` si ce dossier est inclus (`source`/`source-directory`),
  sinon fin de `/etc/network/interfaces` ; nom de fichier compatible `source-directory` (`eth1.100` → `eth1_100`) ;
- démarrage : `auto`/`nfsroot` → `auto` ; `hotplug`/`ifplugd` → `allow-hotplug` ; `manual`/`off` → aucune ligne ;
  une ligne existante du bon type est gardée en place ; les alias `eth0:N` ont leur propre ligne `auto` ;
- méthodes : `dhcp` → `inet dhcp` + `inet6 dhcp` (ou `auto` si c'était déjà `auto`) ; `dhcp4`/`dhcp6` → une seule
  famille ; `static` → `inet static` et/ou `inet6 static` selon les adresses ; `none` → `inet manual` ;
  `autoip` → `inet ipv4ll` ;
- style `address A.B.C.D` + `netmask` conservé s'il était utilisé ; guillemets de `wpa-ssid`/`wpa-psk` conservés ;
- bond : `bond-slaves none` (+ `bond-master` sur les ports) gardé tant que les ports ne changent pas ;
  sinon liste explicite dans `bond-slaves` ;
- nom d'hôte : `/etc/hostname` + `hostname` ; « nom d'hôte par DHCP » non pris en charge (journalisé).

yast2 `NetworkService` : avec ifupdown, `ReloadOrRestart` ne redémarre plus tout (l'écrivain a déjà fait
`ifdown`/`ifup` ciblés) : `ifup -a` + activation de `networking.service` si le backend change ; `Restart` =
`systemctl restart networking` (ou `ifdown -a` / `ifup -a` sans systemd) ; le service `network` (alias SUSE)
est remplacé par le service du backend quand l'alias n'existe pas.

Limites connues de l'écriture :
- les commentaires placés à l'intérieur d'un bloc modifié sont perdus (ceux d'un bloc inchangé sont gardés) ;
- `bond-master` n'est ni ajouté ni retiré sur les ports quand la liste des ports change ;
- les routes sans interface vont sur l'interface dont le réseau contient la passerelle, sinon ne sont pas
  écrites (avertissement) ;
- `wpa-conf`, EAP, clés WEP : non écrits.
- règles udev rechargées seulement si `udevadm` est installé (absent des images Docker) ;
- `Lan.Write` écrit encore `.sysconfig.windowmanager.KDE_USE_IPV6` (SUSE) : échec sans effet, journalisé.

Résultat (2026-12-02) : 78 tests rspec OK ; test réel `scripts/05-test-ecriture.sh` (yast2 lan dans un
espace de noms réseau isolé) : route ajoutée, eth1 DHCP → statique, DNS mis à jour dans le bloc et dans
`/etc/resolv.conf`, reste des fichiers intact ; `ifup` lancé sur l'interface modifiée démarrée au boot.

### Étape 6 — VM Debian 12 (VirtualBox)
VM « debian 12 » (Debian 12.15, systemd, udev, ifupdown 0.8.41, NetworkManager installé) :
`enp0s3` = NAT/DHCP (accès SSH 127.0.0.1:2222, jamais modifiée par les tests), `enp0s8` = réseau interne
`yasttest` (carte de test). Installation par `scripts/06-install-vm.ps1` : `apt install` des `.deb`
(sauf yast2-devtools) ; plus aucun `gem install` depuis les paquets `ruby-*-deb12` (2026-12-05).

Smoke test (2026-12-04) : `.probe.netcard` voit enp0s3 et enp0s8 ; `Package.Installed("NetworkManager")`
traduit en `network-manager` ; backend détecté `:ifupdown` (NetworkManager activé, mais ifupdown configure
enp0s3) ; lecture ifupdown sans problème (enp0s3 dhcp4/hotplug, DNS statique, nom d'hôte).

Test réel `yast2 lan` (2026-12-04), enp0s8 en statique 192.168.50.1/24, démarrage « At Boot Time » :
- fichier créé `/etc/network/interfaces.d/enp0s8` (`auto enp0s8` / `iface enp0s8 inet static` /
  `address 192.168.50.1/24`), `/etc/network/interfaces` non modifié ;
- adresse active aussitôt (règles udev rechargées, `ifup enp0s8`), aucune fenêtre d'erreur ;
  NetworkManager voit enp0s8 « connected (externally) » et ne la gère pas ;
- `systemctl restart networking` : enp0s3 (allow-hotplug) et enp0s8 (auto) reviennent ;
- redémarrage de la VM : enp0s8 a 192.168.50.1/24 au boot, `networking.service` actif.
Scénarios sur enp0s8 (`scripts/07-vm-scenarios.rb`, code YaST sans interface, configuration appliquée
pour de vrai, contrôle du fichier, de `ip` et de la relecture) — tous OK le 2026-12-04 :

| Scénario | Vérifié |
|----------|---------|
| route / unroute | `up ip route add 10.20.0.0/16 via 192.168.50.254` écrit, route active, relue ; puis retirée |
| vlan / unvlan | paquet `vlan` installé par `PackageSystem` (apt-get) ; `enp0s8.100` 802.1Q id 100 en 192.168.100.1/24 ; supprimé (lien et fichier) |
| bridge / unbridge | `bridge-utils` installé ; br0 192.168.50.1/24 avec enp0s8 en port (`inet manual`), **tient au redémarrage** ; supprimé, enp0s8 retrouve son adresse |
| bond / unbond | `ifenslave` installé ; bond0 active-backup 192.168.60.1/24, enp0s8 port ; supprimé |
| dhcp | `inet dhcp` écrit et relu (non appliqué : pas de serveur DHCP sur le réseau interne) |
| static | retour DHCP → statique, enp0s8 de nouveau active |

DHCP en conditions réelles (2026-12-04) — serveur DHCP intégré de VirtualBox sur le réseau `yasttest`
(`VBoxManage dhcpserver add --network=yasttest --server-ip=192.168.50.254 --netmask=255.255.255.0
--lower-ip=192.168.50.100 --upper-ip=192.168.50.199 --enable`, puis `VBoxManage dhcpserver start
--network=yasttest` : sinon il ne démarre qu'à la mise sous tension de la VM) :

| Scénario | Vérifié |
|----------|---------|
| dhcp-live | statique → `inet dhcp` écrit et appliqué : bail 192.168.50.101 obtenu, `dhclient` actif pour enp0s8, relu en dhcp4 ; `/etc/resolv.conf` inchangé, DNS fonctionnel |
| dhcp-check | après redémarrage de la VM : même bail obtenu au boot, `dhclient` actif |
| static | DHCP → statique : 192.168.50.1/24, bail libéré (plus d'adresse DHCP ni de `dhclient` pour enp0s8) |

LACP réel (2026-12-04) — 4 cartes ajoutées à la VM, câblées deux à deux par les réseaux internes
`lacp-a` (enp0s9 ↔ enp0s16) et `lacp-b` (enp0s10 ↔ enp0s17). En face du bond YaST, un partenaire LACP
(`scripts/08-lacp-partner.sh`) : bond Linux 802.3ad dans l'espace de noms `lacppeer`, qui joue le switch.

| Scénario | Vérifié |
|----------|---------|
| lacp | bond 802.3ad 1 port : `bond-lacp-rate fast`, `bond-xmit-hash-policy layer3+4`, `bond-miimon 100` actifs dans `/proc/net/bonding`, relus |
| lacp2 | bond1 (enp0s9 + enp0s10) `mode=802.3ad miimon=100 lacp_rate=fast xmit_hash_policy=layer3+4`, ports configurés comme le fait la fenêtre de bond de YaST (sans adresse, hotplug) : négociation LACP réussie (MAC du partenaire reçue, un seul agrégateur pour les 2 ports), ping à travers l'agrégat |
| lacp2-failover | enp0s9 coupée : le trafic continue par enp0s10 ; enp0s9 revient dans l'agrégat |
| lacp2-check | **après redémarrage** : bond1 monté au boot avec ses 2 ports, renégocie avec le partenaire, ping OK |

Artefact de l'environnement de test, pas de YaST : le réseau interne de VirtualBox ne livre les trames
qu'à l'adresse MAC d'origine d'une carte ; le 2ᵉ port d'un bond (qui prend la MAC du 1ᵉʳ) ne recevait
rien. Les scripts de test mettent les ports en mode promiscuité ; un vrai switch apprend les MAC.

Correction issue de ce test : NetworkManager (installé sur la VM) gérait encore les ports du bond et
y lançait du DHCP, car il ne relit `/etc/network/interfaces` qu'à son démarrage. L'écrivain ifupdown
fait maintenant `nmcli device set <carte> managed no` pour les interfaces qu'il configure (et `yes`
pour celles qu'il retire), seulement si NetworkManager tourne.

Corrections issues de ces tests (yast-network) :
- `Backends::Ifupdown#packages_for` + `Lan.Packages` : l'étape « paquets » de yast2 lan installe
  `bridge-utils`, `ifenslave`, `vlan`, `wpasupplicant` selon les types de connexion utilisés ;
- après `ifdown`, les adresses globales des interfaces modifiées sont vidées (`ip address flush`) :
  sinon une configuration modifiée sans être appliquée, ou un `ifup` précédent en échec, faisait échouer
  `ifup` (« RTNETLINK answers: File exists ») ;
- un fichier de `interfaces.d` vidé par la suppression d'une interface est effacé.

Messages sans conséquence dans le y2log : `network.service` (alias SUSE) introuvable,
lecture de `dev_port` dans `/sys/class_net/…` (upstream).

### Vérifications en réel (priorité 7, 2026-12-05)
Corrections apportées :
- `/etc/hosts` : l'écrivain ifupdown n'appelait pas le module Host ; la ligne « adresse nom » d'une
  interface statique est maintenant ajoutée / mise à jour, et retirée avec l'interface.
- `bond-master` : l'option est ajoutée ou retirée sur un port quand la liste des ports d'un bond
  change (cas `bond-slaves none`), même si la connexion du port n'a pas changé.
- Options de module (`/etc/modprobe.d/50-yast.conf`) : vider les options retire la ligne `options`
  (une table vide laissait les anciennes) ; l'agent `.modules` ajoute une ligne vide à chaque écriture,
  les lignes vides consécutives sont fusionnées après coup.
- IPv6 : le réglage `/etc/sysconfig/windowmanager` (KDE_USE_IPV6) propre à SUSE n'est plus écrit.

Sans équivalent ifupdown (comportement documenté, pas d'erreur) : activation « jamais » (= manuelle),
« ifplugd » + priorité (= `allow-hotplug`), « NFSroot » (= `auto`) ; zone de pare-feu (firewalld absent
par défaut). Renommage udev vérifié avec deux redémarrages (`enp0s8` → `yt0` → `enp0s8`).

### Zeroconf, nom d'hôte par DHCP, IPoIB (2026-12-05)
- DHCP+Zeroconf (`dhcp+autoip` de SUSE) : `iface X inet ipv4ll` puis `iface X inet dhcp`. ifupdown
  lance `avahi-autoipd`, puis dhclient ; les crochets dhclient du paquet `avahi-autoipd` l'arrêtent à
  l'obtention d'un bail et le relancent quand DHCP échoue. Ces crochets agissent sur toute interface
  DHCP dès que `avahi-autoipd` est installé (comportement de Debian, pas de YaST).
- Nom d'hôte par DHCP (`DHCLIENT_SET_HOSTNAME`) : crochet de sortie dhclient
  `yast-dhcp-hostname`, le choix (toutes / une carte) est noté sur sa ligne `# YAST_DHCP_HOSTNAME=`.
  Nom appliqué à chaque bail (BOUND, RENEW, REBIND, REBOOT), `/etc/hostname` n'est pas modifié
  (nom temporaire, comme sur SUSE) ; « non » retire le crochet et remet le nom statique.
- Mode IPoIB : `pre-up echo connected|datagram > /sys/class/net/$IFACE/mode`.
- iBFT : sans équivalent ifupdown (open-iscsi configure l'interface dans l'initramfs).

### Zone de pare-feu : firewalld (2026-12-05)
Debian 12 installe `nftables` (service désactivé, tout est autorisé) mais pas firewalld ; les zones sont
une notion de firewalld, et le code pare-feu de YaST (`y2firewall`) ne parle qu'à firewalld. Choix :
**firewalld du dépôt Debian** (1.3.3, `FirewallBackend=nftables` : les règles restent des règles nftables).
- Sans firewalld, l'onglet Général propose quand même les zones par défaut (block, dmz, drop, external,
  home, internal, public, trusted, work) ; choisir une zone ajoute `firewalld` aux paquets installés
  par apt avant l'écriture (fenêtre de confirmation de YaST), puis `Lan.Write` affecte les zones
  (`firewall-cmd --permanent --zone=… --change-interface=…`).
- Il n'y a pas de `ZONE=` dans `/etc/network/interfaces` : la zone est lue dans la configuration
  permanente de firewalld. Une zone seule modifiée ne réécrit ni ne redémarre l'interface.
- Installer firewalld l'active : tout ce qui entre est bloqué sauf les services de la zone (dans
  « public », la zone par défaut : ssh, dhcpv6-client). Ne pas activer `nftables.service` en même temps.
- Sur SUSE (pas de `/etc/debian_version`), l'écran garde « Firewall is not installed. ».

### Activation « à la connexion du câble » : ifplugd (2026-12-05)
STARTMODE=ifplugd de SUSE → **paquet Debian `ifplugd`** (ajouté à `Lan.Packages`).
- L'interface est listée dans `INTERFACES` de `/etc/default/ifplugd` et n'a ni `auto` ni `allow-hotplug` :
  le démon lance `ifup` quand un câble est branché, `ifdown` quand il est retiré (`/etc/ifplugd/action.d/ifupdown`).
  YaST ne garde que ses propres noms dans la liste ; `auto` / `all` ne sont pas touchés.
- `Lan.Write` arrête le démon des interfaces modifiées avant `ifdown` (avec `-q`, l'arrêt ne déconfigure pas),
  ne lance pas `ifup` lui-même sur ces interfaces, puis redémarre `ifplugd.service`.
- **Priorité** (IFPLUGD_PRIORITY ≠ 0 : une seule interface active, la câblée de plus haute priorité) : script
  `/etc/ifplugd/action.d/yast-priority`, écrit par YaST, qui déconfigure les autres en gardant leur lien levé
  (pour voir le câble). Les priorités sont sur sa ligne `# YAST_IFPLUGD_PRIORITIES=` (dpkg-reconfigure ne garde
  pas les commentaires de `/etc/default/ifplugd`). Pour l'interface de l'événement, le script se fie à ifplugd
  et non au `carrier`, encore en renégociation juste après `ifup`.
- Bug corrigé aussi pour SUSE : la priorité n'entrait pas dans l'égalité (`Yast2::Equatable`) ; une priorité
  changée seule n'était jamais écrite.
- Sur la VM, `ifplugd.service` démarre après `network-online.target` : il attend `NetworkManager-wait-online`
  (60 s, à cause des ports du partenaire LACP gérés par NetworkManager avant leur passage dans le netns).

### Vérifications restantes (2026-12-05)
- **MTU** : ifupdown ne règle le MTU que s'il a l'option `mtu` ; quand YaST la retire, l'écrivain remet
  1500 (`ip link set … mtu 1500`) après `ifdown` (sauf InfiniBand, dont la valeur par défaut diffère).
- **Ports virtuels d'un bond** (dummy, VLAN, TAP…) : YaST met tous les ports en « hotplug » (wicked crée
  les ports virtuels à la demande). Avec ifupdown, `allow-hotplug` ne se déclenche jamais pour un
  périphérique qui n'existe pas encore, et ifenslave ne peut rattacher depuis `bond-slaves` qu'un port
  existant. Un port virtuel est donc écrit `auto` avec `bond-master <bond>` (son propre `ifup` le crée et
  le rattache) et n'est plus listé dans `bond-slaves` ; le lecteur réunit `bond-slaves` et les `bond-master`.
- **Module VNC** (`org.opensuse.yast.Remote.desktop`) : `Hidden=true`, le centre de contrôle ne l'affiche
  plus ; `yast remote` existe toujours.
- Pilotage ncurses dans tmux : Échap seul vaut « Annuler » ; les raccourcis passent par `M-<lettre>`
  (Alt), les boutons par les touches de fonction affichées en bas.

### Centre de contrôle `yast` : premier groupe vide (2026-12-05)
`clients/menu.rb` (yast-yast2) calculait le groupe affiché à l'ouverture avant de retirer les groupes
sans module. Sur Debian le premier groupe de la liste est vide : il était caché, mais c'est lui qui
remplissait le panneau de droite (vide sous « System » tant qu'on ne bougeait pas). Le premier groupe
est maintenant pris après le filtrage. Vérifié dans la session tmux de la VM.

### PC physique, Debian 12 neuve (2026-12-05)
Debian 12.15 de bureau (NetworkManager), adaptateur USB RJ45 AX88179 (accès SSH, géré par
NetworkManager, jamais modifié) et carte Wi-Fi Intel 7265 (`wlo1`).
- **Corrigé** : `apt install` des `.deb` suffisait en apparence, mais `yast2 lan` s'arrêtait sur
  « cannot load such file -- cheetah » : les gems n'étaient installées que par `gem install` dans le
  script de la VM. Elles sont maintenant dans des paquets (étape `gems`, voir étape 2). Deuxième
  erreur trouvée ensuite : `abstract_method` et `cheetah` lisent un fichier `VERSION` hors de `lib/`.
- Après correction, sans aucune préparation : `yast2 lan list` voit les deux cartes, backend détecté
  `NetworkManager`, l'assistant s'ouvre avec l'avertissement de SUSE (« Network is currently handled by
  NetworkManager… »), onglets lisibles, sortie sans écriture.
- Interface en anglais même avec `LANG=fr_FR.UTF-8` : les traductions (`yast2-trans-*` sur SUSE,
  dépôt `yast-translations`) ne sont pas portées.

### VM : carte Wi-Fi (2026-12-05)
Clé USB Realtek RTL8188EUS (0bda:8179) passée à la VM par un filtre USB VirtualBox.
- Noyau 6.1 de Debian 12 : seul le pilote « staging » `r8188eu` la gère ; le micrologiciel se charge
  (`firmware-realtek`, dépôt `non-free-firmware`) mais aucun réseau n'est vu.
- Noyau **6.12 de bookworm-backports** : pilote `rtl8xxxu` ; avec le contrôleur USB 2.0 (EHCI) de
  VirtualBox, « failed to parse EFuse » ; avec le contrôleur **USB 3.0 (xHCI)**, la clé fonctionne.
  Les noyaux 6.1 restent installés (menu GRUB « Advanced options »).
- NetworkManager lance ses propres recherches de réseaux sur une carte qu'il gère, ce qui fait échouer
  celles de `iw` / `iwlist` : `nmcli device set <carte> managed no` avant un scan manuel. Une fois la
  carte déclarée dans `/etc/network/interfaces` par YaST, NetworkManager la laisse de toute façon.
- YaST détecte la clé (`.probe.netcard`, type Wi-Fi) ; le socle YaST fonctionne à l'identique sur 6.12.

### Backend NetworkManager complet (2026-12-05)
Sur SUSE, en mode NetworkManager, YaST grise la vue d'ensemble, le DNS et le routage. Sur Debian,
YaST lit et écrit les profils « keyfile » de NetworkManager (nouveaux fichiers dans
`src/lib/y2network/network_manager/`) :
- `keyfile.rb` : fichier INI qui garde l'ordre, les commentaires et les clés inconnues ; une section
  vide écrite par NetworkManager (`[proxy]`) est gardée, une section vidée par YaST est retirée ;
  noms longs des réglages acceptés (`802-3-ethernet`, `802-11-wireless`, `802-11-wireless-security`).
- `profiles.rb` : profils de `/etc/NetworkManager/system-connections` et de `/run` (tous les noms de
  fichier, sauf fichiers cachés et sauvegardes `~`, `.bak`, `.dpkg-*`…). Profil choisi pour une carte :
  par nom d'interface, sinon par connexion active, sinon par adresse MAC ; à égalité, l'actif, puis
  celui qui démarre seul, puis la plus haute priorité, puis celui de `/etc`.
- `profile_reader.rb` / `profile_writer.rb` : correspondance profil ↔ connexion YaST.

  | YaST | NetworkManager |
  |---|---|
  | DHCP / DHCP4 / DHCP6 / statique | `ipv4.method` / `ipv6.method` = `auto`, `manual`, `ignore`, `disabled` |
  | Zeroconf, DHCP+Zeroconf | `link-local`, `auto` + `link-local=enabled` |
  | Adresses et alias | `address1..N` (l'adresse 0.0.0.0 provisoire de YaST n'est jamais écrite) |
  | Routes | `gateway`, `routeN=dest/préfixe,passerelle,métrique` |
  | Démarrage manuel / à la connexion du câble | `autoconnect=false` / `autoconnect-priority` |
  | Options DHCP globales | `dhcp-client-id`, `dhcp-send-hostname`, `dhcp-hostname`, `never-default` |
  | Options ethtool `-K` / `-s` | `[ethtool] feature-*`, `speed`, `duplex`, `auto-negotiate` |
  | Bond, bridge, VLAN, TUN/TAP, Wi-Fi | sections `[bond]`, `[bridge]`, `[vlan]`, `[tun]`, `[wifi]`, `[wifi-security]`, `[802-1x]` |
  | DNS | DNS global : `conf.d/50-yast-dns.conf` (`[global-dns]`, `[global-dns-domain-*]`) |
- `config_reader.rb` : lit d'abord `/etc/network/interfaces` (NetworkManager laisse ces cartes à
  ifupdown), puis les profils pour les autres cartes. `Config.system_source` choisit ce lecteur sur
  Debian quand NetworkManager est le backend.
- `config_writer.rb` : écrit seulement les profils des connexions modifiées, puis `nmcli connection
  reload` et `nmcli --wait 30 connection up` des connexions modifiées (les maîtres d'abord) ;
  `nmcli general reload` si le DNS a changé. Une carte encore décrite dans `/etc/network/interfaces`
  et modifiée passe à NetworkManager (bloc mis de côté).
- Écrans débloqués sur Debian : vue d'ensemble sans avertissement, DNS, transfert IPv4/IPv6, table et
  boutons de routage.

Découvertes sur le PC et la VM, toutes corrigées :
- les profils de l'installeur Debian n'ont pas d'extension `.nmconnection` et pas d'`interface-name` ;
  l'ancienne syntaxe met la passerelle dans `address1=ip/préfixe,passerelle` ;
- un profil générique sans interface prenait une carte que YaST venait de configurer (port de bond
  volé) : à la création d'un profil Ethernet, la carte est exclue des profils génériques par
  `[match] interface-name=!carte;` ;
- les profils `nm-generated` de `/run` (cartes sans configuration) ne sont pas une configuration :
  ils ne sont plus convertis en blocs ifupdown au retour à ifupdown ;
- le DNS global n'est écrit que si le DNS change (il figeait les serveurs DHCP lors de la bascule) et
  il est retiré au retour à ifupdown ;
- `nmcli device set X managed no` (posé par YaST au passage à ifupdown) survit aux redémarrages de
  NetworkManager dans `/run/NetworkManager/devices` : au retour à NetworkManager, enp0s3 restait non
  gérée (perte du SSH). L'état est maintenant effacé même quand NetworkManager n'est pas encore lancé ;
- au passage à ifupdown, NetworkManager, encore lancé, reprenait le bond recréé par ifenslave et lui
  remettait son adresse (« Address already assigned ») : il est arrêté avant les `ifup`, et un `ifup`
  raté d'une carte rendue par NetworkManager est retenté une fois après nettoyage ;
- `ifup` d'une carte DHCP sans serveur bloque environ une minute : la carte de la route par défaut
  (accès SSH) est maintenant remontée en premier.

Premier usage réel (2026-12-06) : connexion du PC au Wi-Fi depuis l'écran `yast2 lan`.
- **Corrigé** : le premier enregistrement échouait (« Secrets were required, but not provided ») avec
  la bonne clé. `nmcli connection reload` laisse NetworkManager démarrer seul le nouveau profil ;
  le `nmcli connection up` de YaST, lancé 0,4 s après, coupait la négociation WPA en cours, que
  wpa_supplicant prenait pour une mauvaise clé (`WRONG_KEY`, réseau bloqué 10 s). YaST attend
  maintenant jusqu'à 3 s que NetworkManager démarre un profil qui n'était pas actif et ne lance
  `connection up` que sinon. Vérifié sur le PC : profil Wi-Fi recréé par YaST, connecté du premier coup.
- Comportement de SUSE conservé : en passant une carte en DHCP, YaST propose de supprimer la route
  par défaut statique (« A static default route is defined… »). Accepté, il retire la passerelle
  du profil filaire ; la route par défaut vient alors du DHCP du Wi-Fi.
- Routes statiques et options DHCP vérifiées sur le PC (scénarios `routes`, `unroutes`, `dhcp`,
  `undhcp` de `scripts/17-nm-scenarios.rb`, tous OK, aucune correction de YaST nécessaire) :
  - les routes sont numérotées dans l'ordre : routes de la carte, puis routes sans interface
    rattachées par leur passerelle ;
  - NetworkManager ignore les paires veth (règle udev `85-nm-unmanaged.rules`) sauf si elles
    s'appellent `eth[0-9]*` : le test DHCP utilise `eth9` ;
  - l'identifiant client est envoyé en type 0 (`00:` + texte) ; les options étant globales, le
    Wi-Fi du PC les a reçues aussi le temps du test (nouvelle adresse, plus de route par défaut),
    puis a retrouvé son adresse.
- Redémarrage du PC : profils (empreintes), connexions actives, adresses, routes (dm0 avec ses trois
  routes, passerelle filaire, Wi-Fi) identiques avant et après ; Wi-Fi reconnecté seul, `yast routing
  list` relit les routes.

Vérifications : PC (accès SSH par un adaptateur USB jamais modifié, empreinte du profil identique du
début à la fin), `scripts/17-nm-scenarios.rb` : `noop`, `dummy`, `dummy-edit`, `dummy-manual`,
`bridge`, `vlan`, `wifi` (clé de test, jamais activé), `dns`, `undns`, `cleanup` tous OK. VM :
`scripts/11-backend-switch.sh` avec deux allers-retours NetworkManager ↔ ifupdown, tous les contrôles
OK, bond LACP remonté sans avertissement. rspec : 469 exemples, 0 échec.

### Qualité des paquets : lintian, mise à jour, désinstallation (2026-12-06)
Révision des paquets passée à `~deb12+2`. Nouvelle finition commune (`tidy_package` dans
`build.sh`, appelée par `make_deb`) :
- binaires et bibliothèques allégés (`strip --strip-unneeded`), `.so` en 0644, bit d'exécution
  retiré des fichiers qui ne sont ni ELF ni scripts, fichiers 0444 en 0644, `.gitignore` retirés ;
- pages de manuel compressées, liens refaits (`yast.8.gz -> yast2.8.gz`, sinon `man yast` cassé) ;
- `/usr/share/doc/<paquet>/copyright` (licence et origine de chaque dépôt : LGPL-2.1/3 pour libyui,
  GPL-2.0 pour YaST, MIT / LGPL-3.0 pour les gems) et `changelog.gz` ;
- dépendances : `ruby3.1` pour `yast2-ruby-bindings-deb12` (`y2start`), `ruby` pour
  `yast2-core-deb12` (`ybcdump`) ; plus de dépendance sur les paquets essentiels (tar, hostname,
  util-linux) ;
- `yast2-deb12` : script `postrm` qui retire `/var/log/YaST2` et `/var/lib/YaST2` à la purge.

Restent signalés par lintian, sans effet : adresse du mainteneur `root@localhost`, `RUNPATH`
`/usr/lib/YaST2/plugin` (greffons YaST), fichiers `.la` (chargement des greffons), noms de paquets
différents des SONAME.

Cycle de vie vérifié sur la VM (`scripts/18-package-lifecycle.sh`, tous les contrôles OK) :
mise à jour `~deb12+1` → `~deb12+2` (gems installées par `gem install` remplacées par les paquets),
`apt remove` (plus aucun fichier des paquets, commande `yast` retirée), `dpkg --purge` (plus de
`/etc/YaST2`, `/usr/share/YaST2`, `/usr/lib/YaST2`, `/var/lib/YaST2`, `/var/log/YaST2`),
réinstallation sur un système sans YaST. Après chaque phase : fichiers réseau, services et adresses
identiques, passerelle et DNS joignables. PC mis à jour en `~deb12+2`, profils inchangés.

### Bibliothèques YaST (autotools)
`y2tool get-lib` renvoie `lib` sur Debian : les bibliothèques YaST vont dans `/usr/lib`
(et `/usr/lib/YaST2/plugin`), pas dans le répertoire multiarch.

### Écarts de build (options)
- libyui, libyui-ncurses : `-DWERROR=OFF` (GCC 12 émet des avertissements absents de GCC 7 sur SLE 15),
  `-DBUILD_EXAMPLES=OFF`, `-DBUILD_DOC=OFF`.
- yast-core : `FlexLexer.h` est fourni par `libfl-dev` sur Debian (inclus dans `flex` sur SUSE).
- yast-ruby-bindings : `-DLIB=lib` (comme le .spec SUSE), `-DCMAKE_SKIP_RPATH=1`, et
  `CMAKE_MODULE_PATH` pointant vers `/usr/share/cmake/Modules` où devtools installe
  `FindYast.cmake` (c'est le `CMAKE_ROOT` de SUSE, pas celui de Debian).
- Dépôt ajouté : `yast-hardware-detection` (agent `.probe`, compilé contre libhd de Debian).
