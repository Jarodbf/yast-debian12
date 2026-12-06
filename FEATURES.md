# yast2 lan sur Debian 12 — inventaire des fonctions

Objectif : toutes les fonctions réseau du YaST de SUSE (SLE 15 SP6) disponibles sur Debian 12,
sans réglage particulier. Inventaire fait le 2026-12-04 à partir du code de yast-network
(65 widgets, 11 types d'interface, 5 clients en ligne de commande) et vérifié sur la VM Debian 12.

Légende :
- ✅ **VM** : fonctionne, vérifié en réel sur la VM (configuration appliquée, et redémarrage quand c'est indiqué)
- ✅ **tests** : fonctionne d'après les tests rspec, pas encore vérifié en réel
- ⚠️ : partiel, ou code présent mais jamais testé sur Debian
- ❌ : manque, ou mauvais comportement sur Debian — à corriger
- — : sans objet sur Debian / sur PC

## 1. Vue d'ensemble

| Fonction | État | Remarque |
|---|---|---|
| Liste des cartes (détection hwinfo) | ✅ VM | 6 cartes Intel détectées |
| Ajouter / modifier / supprimer une interface | ✅ VM | écran `yast2 lan` + scénarios |
| Installation des paquets nécessaires (fenêtre « These packages need to be installed ») | ✅ VM | parcours complet dans le vrai `yast2 lan` (ncurses) : choix « On Cable Connection », fenêtre de confirmation, [Install], ifplugd installé par apt, configuration écrite et appliquée |
| Type Ethernet | ✅ VM | statique, DHCP, redémarrage |
| Type Bond | ✅ VM | active-backup, **LACP 802.3ad réel** (négociation, panne de lien, redémarrage) |
| Type Bridge | ✅ VM | port + redémarrage |
| Type VLAN | ✅ VM | 802.1Q id 100 |
| Type Wi-Fi | ✅ VM | vraie carte USB ; tous les modes de chiffrement (voir § 7) |
| Type Dummy | ✅ VM | **corrigé** : créée par `pre-up ip link add … type dummy`, supprimée par `post-down` ; conservée au redémarrage |
| Type TUN / TAP | ✅ VM | **corrigé** : `pre-up ip tuntap add … mode tun/tap user … group …` ; propriétaire et groupe appliqués ; conservée au redémarrage |
| Type InfiniBand (IPoIB) | ✅ tests | adresse et mode IPoIB écrits ; pas de matériel InfiniBand pour tester en réel |
| Types s390 (qeth, ctc, lcs, hsi, ficon) | — | mainframe IBM uniquement |

## 2. Onglet Général

| Fonction | État | Remarque |
|---|---|---|
| Activation « au démarrage » | ✅ VM | `auto` |
| Activation « au branchement » (hotplug) | ✅ VM | `allow-hotplug` |
| Activation « manuelle » | ✅ VM | aucune ligne `auto` |
| Activation « jamais » (off) | — | pas d'équivalent ifupdown : même résultat que « manuelle » (`ifup` à la main reste possible) |
| Activation « à la connexion du câble » (ifplugd) + priorité | ✅ VM | **corrigé** : paquet Debian `ifplugd` (installé automatiquement), interface listée dans `INTERFACES` de `/etc/default/ifplugd`, sans ligne `auto` ; câble débranché → interface déconfigurée, rebranché → reconfigurée, tenu au redémarrage ; **priorité** appliquée par le script `/etc/ifplugd/action.d/yast-priority` (seule l'interface câblée de plus haute priorité est configurée, bascule vérifiée dans les deux sens) ; un changement de priorité seul est maintenant vu comme une modification |
| Activation « sur NFSroot » | — | pas d'équivalent : écrit comme `auto` ; l'interface de la racine NFS n'est jamais arrêtée par YaST (détection `findmnt`) |
| MTU | ✅ VM | appliqué, tenu au redémarrage ; **corrigé** : retirer le MTU remet 1500 tout de suite (ifupdown ne touche pas au MTU sans option `mtu`) |
| Zone de pare-feu | ✅ VM | **corrigé** : firewalld (paquet Debian, moteur nftables) ; les zones sont proposées même sans firewalld, qui est alors installé par apt quand une zone est choisie ; zone tenue au redémarrage, retour à la zone par défaut ; changer seulement la zone ne redémarre pas l'interface |
| Nom de l'interface / renommage udev (MAC ou bus) | ✅ VM | règle MAC dans `70-persistent-net.rules`, bloc renommé ; nouveau nom actif et adressé après redémarrage, puis retour au nom d'origine |
| Mode IPoIB (connected / datagram) | ✅ tests | **corrigé** : `pre-up echo <mode> > /sys/class/net/$IFACE/mode` (pas d'option ifupdown) ; mode par défaut = pas de ligne |

## 3. Onglet Adresse

| Fonction | État | Remarque |
|---|---|---|
| Pas d'adresse (port de bond / bridge) | ✅ VM | `inet manual` |
| DHCP IPv4 | ✅ VM | bail obtenu, redémarrage, libération du bail |
| DHCP IPv6 / IPv4+IPv6 | ✅ VM | **corrigé** : écrit `inet6 auto` (SLAAC + DHCPv6 sans état), comme l'installeur Debian ; `inet6 dhcp` faisait échouer `ifup` sans serveur DHCPv6 |
| Zeroconf / DHCP+Zeroconf (autoip) | ✅ VM | **corrigé** : Zeroconf = `inet ipv4ll` ; DHCP+Zeroconf = `inet ipv4ll` + `inet dhcp` (+ `inet6 auto`) : adresse 169.254.x.x sans serveur DHCP, rendue dès qu'un bail arrive (crochets dhclient d'avahi-autoipd) ; `avahi-autoipd` installé automatiquement |
| iBFT | — | pas d'équivalent ifupdown : sur Debian, l'interface iBFT est configurée par open-iscsi dans l'initramfs ; écrit comme `manual` (YaST n'y touche pas) |
| Adresse statique, masque ou préfixe | ✅ VM | |
| Nom d'hôte associé à l'adresse (`/etc/hosts`) | ✅ VM | **corrigé** : la ligne n'était jamais écrite par l'écrivain ifupdown ; ajoutée, mise à jour, retirée avec l'interface |
| Adresses supplémentaires (+ libellé `eth0:N`) | ✅ VM | alias `enp0s8:1` actif avec son libellé, tenu au redémarrage, retiré proprement |
| Adresse distante (point à point) | ✅ tests | `pointopoint` écrit ; pas de lien point à point dans la VM |
| ID et carte parente du VLAN | ✅ VM | |

## 4. Onglet Matériel

| Fonction | État | Remarque |
|---|---|---|
| Module noyau et ses options | ✅ VM | **corrigé** : `/etc/modprobe.d/50-yast.conf` ; vider les options retire maintenant la ligne, plus d'accumulation de lignes vides |
| Options ethtool | ✅ VM | **corrigé** : lignes `pre-up /usr/sbin/ethtool …` (formes SUSE `-K iface …` et `speed … duplex …`, séparées par `;`), appliquées et **conservées au redémarrage** ; paquet `ethtool` installé automatiquement |
| Bouton « faire clignoter » | ✅ VM | `ethtool -p` (dépendance du paquet yast2-network) |

## 5. Onglets Bond et Bridge

| Fonction | État | Remarque |
|---|---|---|
| Ports du bond | ✅ VM | ports passés « sans adresse » comme sur SUSE |
| Options du bond (7 modes proposés, texte libre) | ✅ VM | 802.3ad + `lacp_rate`, `xmit_hash_policy`, `miimon` ; active-backup |
| Paquet `ifenslave` installé automatiquement | ✅ VM | |
| Ajout / retrait d'un port de bond, `bond-master` | ✅ VM | **corrigé** : ajouté / retiré sur les ports (cas `bond-slaves none`) ; un port virtuel (dummy, VLAN…) porte `bond-master` et `auto` au lieu d'être dans `bond-slaves` (ifenslave ne peut pas rattacher un port qui n'existe pas encore) ; ajout, redémarrage, retrait vérifiés sur un bond de test avec un port dummy |
| Ports du bridge, STP, délai | ✅ VM | `bridge-utils` installé automatiquement |

## 6. Onglet Nom d'hôte / DNS

| Fonction | État | Remarque |
|---|---|---|
| Nom d'hôte statique | ✅ VM | `/etc/hostname` + `hostname` (`yast dns edit hostname=…`) |
| Nom d'hôte fourni par DHCP | ✅ VM | **corrigé** : « non » / « oui : toutes » / « oui : <carte> » ; crochet `/etc/dhcp/dhclient-exit-hooks.d/yast-dhcp-hostname` (dhclient de Debian ne change le nom que s'il vaut `localhost`) ; option active avec ifupdown |
| « Modifier la configuration DNS » : Seulement manuellement / Politique par défaut / Personnalisée | ✅ VM | **corrigé** : « Seulement manuellement » ne touche à rien ; « par défaut » écrit selon ce qui gère `/etc/resolv.conf` (fichier, resolvconf, systemd-resolved) ; « personnalisée » force l'une de ces 3 méthodes ; choix gardé dans `/etc/YaST2/debian-network.conf` |
| Serveurs DNS et domaines de recherche | ✅ VM | testé avec un `/etc/resolv.conf` simple, avec resolvconf (`dns-nameservers`) et avec systemd-resolved (`resolvectl`) |

## 7. Wi-Fi

| Fonction | État | Remarque |
|---|---|---|
| ESSID | ✅ VM | `wpa-ssid` |
| WPA-PSK | ✅ VM | connexion réelle à un point d'accès WPA2 (clé USB Realtek), bail DHCP, routeur joignable |
| Ouvert (sans chiffrement) | ✅ VM | `wpa-key-mgmt NONE` accepté par wpa_supplicant |
| WEP (clés) | ✅ VM | **corrigé** : `wpa-wep-key0..3` (hexadécimal ou `s:` ASCII), clé par défaut, authentification partagée ; les clés « passphrase » (`h:`) n'existent pas sous wpa_supplicant (signalé) |
| WPA-EAP (TLS, TTLS, PEAP, identité, certificats) | ✅ VM | **corrigé** : réglages acceptés par wpa_supplicant (`wpa_cli get_network`) ; pas de serveur EAP pour une authentification complète |
| Mode (géré, ad-hoc, maître) | ✅ VM | **corrigé** : `wpa-mode 1/2` |
| Réglages experts (canal, débit, point d'accès) | ✅ VM | **corrigé** : canal → `wpa-frequency`, `wpa-bssid`, `wpa-ap-scan` ; débit → `wireless-rate` (wireless-tools) ; l'identifiant réseau (nwid) n'a pas d'équivalent |
| Recherche des réseaux (bouton Scan) | ✅ VM | `iwlist` (`wireless-tools`, installé automatiquement) : 4 réseaux vus |

Carte Wi-Fi dans la VM depuis le 2026-12-05 : clé USB Realtek RTL8188EUS (`wlxd03745665bb5`), pilote
`rtl8xxxu` du noyau 6.12 de bookworm-backports, contrôleur USB 3.0 de VirtualBox ; détectée par YaST
(`.probe.netcard`), 4 points d'accès vus par `iw` et `iwlist` (bouton Scan).

## 8. Onglet Routage

| Fonction | État | Remarque |
|---|---|---|
| Passerelle par défaut IPv4 (+ carte) | ✅ VM | option `gateway` |
| Passerelle par défaut IPv6 | ✅ VM | route par défaut IPv6 appliquée puis retirée |
| Table de routage : ajout, suppression, options | ✅ VM | `up ip route add …` |
| Transfert IPv4 / IPv6 | ✅ VM | sysctl appliqué et retiré |

## 9. Options globales

| Fonction | État | Remarque |
|---|---|---|
| Méthode de configuration réseau (backend) | ✅ VM | **corrigé** : ifupdown ↔ NetworkManager (blocs mis de côté dans `/etc/network/interfaces.yast-nm` puis remis, profils NetworkManager écrits puis retirés, **y compris un bond LACP**, tenue au redémarrage sous NetworkManager) ; « désactivé » garde la configuration ifupdown et désactive `networking.service` ; en mode NetworkManager, **tout reste modifiable sur Debian** (sur SUSE l'édition est grisée) : voir § 12 ; bascules répétées NetworkManager ↔ ifupdown sans coupure de l'accès SSH |
| Activer / désactiver IPv6 | ✅ VM | **corrigé** : sysctl ; le réglage KDE propre à SUSE n'est plus écrit |
| Options du client DHCP : identifiant client, nom d'hôte envoyé, route par défaut via DHCP | ✅ VM | **corrigé** : `send dhcp-client-identifier` / `send host-name` dans `/etc/dhcp/dhclient.conf` (modifié sur place), route par défaut refusée par le crochet `/etc/dhcp/dhclient-enter-hooks.d/yast-no-default-route` ; vérifié par capture des requêtes DHCP ; plus aucun fichier `/etc/sysconfig/network` |

## 10. Ligne de commande

| Commande | État | Remarque |
|---|---|---|
| `yast lan list`, `yast lan show` | ✅ VM | |
| `yast lan edit` | ✅ VM | adresse modifiée et appliquée |
| `yast lan add`, `yast lan delete` | ✅ VM | |
| `yast routing list / show / ip-forwarding show` | ✅ VM | |
| `yast routing add / delete` | ✅ VM | **corrigé** : appelait l'écrivain wicked et `/sbin/netconfig` (plantage) |
| `yast dns list` | ✅ VM | |
| `yast dns edit` | ✅ VM | serveurs et nom d'hôte ; `DNS.Write` (utilisé par d'autres modules YaST) passe aussi par ifupdown |
| `yast host list` | ✅ VM | |
| Écran « Hostnames » (`yast2 host`) | ✅ VM | ajout, modification, suppression d'une entrée de `/etc/hosts` dans le vrai écran ncurses ; confirmation pour les entrées système ; comme sur SUSE, le fichier est réécrit (les commentaires remontent en tête) |
| `yast remote` (bureau à distance VNC) | — | repose sur des outils SUSE (vncmanager) ; hors périmètre réseau ; **masqué** du centre de contrôle `yast` (`Hidden=true`) |
| Installation sur une Debian 12 neuve | ✅ PC | **corrigé** : gems Ruby emballées en `.deb` (`apt install` suffit) ; backend NetworkManager détecté sur une Debian de bureau |
| Mise à jour, désinstallation, purge des paquets | ✅ VM | `~deb12+1` → `~deb12+2`, `apt remove` et `dpkg --purge` sans reste (journaux compris), réseau inchangé ; contrôlés par lintian |
| Traductions de l'interface | — | choix : interface en anglais uniquement (`yast2-trans-*` de SUSE non porté) |
| Avertissement « Cannot find termcap » | — | message de ncurses quand `TERM` n'est pas défini (SSH sans terminal) ; sans effet |

## 12. Backend NetworkManager

Sur SUSE, YaST ne modifie presque rien quand NetworkManager gère le réseau (vue d'ensemble grisée,
DNS et routage en lecture seule). Sur Debian, YaST lit et écrit les profils NetworkManager
(`/etc/NetworkManager/system-connections`) : toutes les fonctions ci-dessus marchent aussi dans ce mode.

| Fonction | État | Remarque |
|---|---|---|
| Lecture des profils existants | ✅ PC | profils créés par l'installeur Debian, sans extension, sans interface (associés par la connexion active ou l'adresse MAC), noms longs des réglages (`802-3-ethernet`…), passerelle dans `address1=ip/préfixe,passerelle` |
| Modification sur place d'un profil | ✅ PC | seules les clés gérées par YaST changent ; uuid, horodatage, réglages inconnus et commentaires conservés ; profil réécrit seulement s'il change |
| Nouvelle interface (Ethernet, dummy, bridge + port, VLAN, bond + ports) | ✅ PC + VM | profil créé en 0600 et activé (`nmcli connection up`) ; le profil générique « Wired connection » est empêché de prendre la carte (`[match] interface-name=!carte;`) |
| Suppression d'une interface | ✅ PC | profil supprimé |
| Mode de démarrage | ✅ PC | manuel → `autoconnect=false` ; à la connexion du câble → priorité `autoconnect-priority` |
| Adresses, alias, MTU, MAC, ethtool, zone de pare-feu | ✅ PC | `address1..N`, `mtu`, `cloned-mac-address`, section `[ethtool]`, `zone` |
| Wi-Fi (WPA-PSK, WPA-EAP, WEP, mode, canal, BSSID) | ✅ PC | **connexion réelle depuis l'écran `yast2 lan`** (WPA-PSK) ; **corrigé** : YaST n'interrompt plus l'activation lancée par NetworkManager (la clé était refusée au premier essai) ; clé gardée par l'agent de secrets laissée telle quelle |
| DNS (serveurs, domaines de recherche) | ✅ PC | DNS global de NetworkManager : `/etc/NetworkManager/conf.d/50-yast-dns.conf`, retiré quand la liste est vidée ou au retour à ifupdown |
| Routage (route par défaut, routes statiques, transfert IPv4/IPv6) | ✅ PC | `gateway` et `routeN=` dans le profil de la connexion, appliqués au noyau : route avec passerelle et métrique, route sans interface (rattachée à la carte du réseau de sa passerelle), route sur le lien, suppression ; passerelle par défaut remise sur la carte filaire ; transfert par sysctl comme avec ifupdown |
| Options du client DHCP | ✅ PC | `dhcp-client-id`, `dhcp-send-hostname`, `dhcp-hostname`, `never-default` dans **tous** les profils DHCP (options globales, comme sur SUSE) ; vérifié avec un serveur dnsmasq sur une paire veth : identifiant et nom reçus, pas de route par défaut malgré l'option routeur ; retour aux valeurs par défaut propre |
| Tenue au redémarrage | ✅ PC | profils, adresses, routes et Wi-Fi identiques après redémarrage du PC |
| Profils en mémoire (`/run`) | ✅ tests | profil modifié par YaST déplacé vers `/etc` ; profils générés par NetworkManager (`nm-generated`) ignorés |

## 11. Hors périmètre

| Fonction | État |
|---|---|
| AutoYaST (profils `networking`) | — |
| Proposition réseau de l'installeur SUSE | — |
| Client `remote` (VNC) | — |

## Priorités proposées

1. ~~**DNS**~~ : fait le 2026-12-04 (`scripts/09-dns-tests.sh`, 18 contrôles OK sur la VM).
2. ~~**Options du client DHCP**~~ : fait le 2026-12-04 (`scripts/10-dhcp-client-tests.sh`, 26 contrôles OK sur la VM).
3. ~~**Options ethtool**~~ : fait le 2026-12-04 (scénarios `ethtool`, `ethtool-check` après redémarrage, `unethtool`).
4. ~~**Interfaces dummy, TUN et TAP**~~ : fait le 2026-12-04 (scénarios `virtual`, `virtual-check` après redémarrage, `unvirtual`).
5. ~~**Changement de backend**~~ : fait le 2026-12-04 (`scripts/11-backend-switch.sh`, avec retour arrière automatique).
6. ~~**Wi-Fi complet**~~ : fait le 2026-12-05 (`scripts/12-wifi-options-test.sh`, 34 contrôles OK sur la vraie carte Wi-Fi ; connexion WPA2 réelle).
7. ~~**Vérifications en réel**~~ : fait le 2026-12-05 (scénarios `forwarding`, `ipv6gw`, `hosts`, `module`, `ipv6off/on`,
   `rename` + `rename-check` après redémarrage + `unrename`). 4 corrections : `/etc/hosts`, `bond-master`, options de
   module, réglage KDE. Restent sans équivalent (—) : activations off / NFSroot (ifplugd : voir 10).
8. ~~**Derniers ❌**~~ : fait le 2026-12-05 (`scripts/14-zeroconf-dhcp-hostname.sh`, 8 contrôles OK sur la VM) :
   Zeroconf et DHCP+Zeroconf, nom d'hôte par DHCP, mode IPoIB (tests rspec) ; iBFT sans équivalent.
9. ~~**Zone de pare-feu avec firewalld**~~ : fait le 2026-12-05 (`scripts/15-firewall-zone.rb` : installation de
   firewalld par YaST, zone appliquée, redémarrage, changement de zone et retour à la zone par défaut).
10. ~~**Activation à la connexion du câble (ifplugd)**~~ : fait le 2026-12-05 (`scripts/16-startmode.rb` : installation
    d'ifplugd, câble débranché / rebranché, redémarrage, priorités entre enp0s8 et une paire veth, retour à `auto`).
11. ~~**Vérifications restantes**~~ : fait le 2026-12-05 (scénarios `mtu`, `alias`, `bondadd`, `bonddel` avec
    redémarrage ; écrans `yast2 host` et fenêtre d'installation pilotés dans tmux). 2 corrections : MTU retiré,
    ports virtuels de bond. Module VNC masqué du centre de contrôle.
12. ~~**Toutes les fonctions avec NetworkManager**~~ : fait le 2026-12-05 (`scripts/17-nm-scenarios.rb`, 11 scénarios OK
    sur le PC sans jamais toucher la carte d'accès SSH ; 2 allers-retours NetworkManager ↔ ifupdown sur la VM).
