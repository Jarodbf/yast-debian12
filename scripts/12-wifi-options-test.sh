#!/bin/bash
# Étape 6 — vérifie que wpa_supplicant (paquet Debian wpasupplicant) accepte les
# options Wi-Fi écrites par YaST : chaque configuration est écrite par le code de
# YaST sur la vraie carte Wi-Fi, appliquée par ifup, puis relue avec wpa_cli.
# Les réseaux « yast-test-… » n'existent pas : seule la prise en compte des
# réglages est vérifiée (pas d'association). La configuration Wi-Fi d'origine est
# sauvegardée puis remise (reconnexion au vrai réseau).
#
#   SRC=/root/yast-network-src/src bash 12-wifi-options-test.sh
export LANG=C.UTF-8 TERM=dumb
[ -n "$SRC" ] && export Y2DIR="$SRC"
W=wlxd03745665bb5
F=/etc/network/interfaces.d/$W
BACKUP=/root/wifi-backup
FAILED=0

check() {
  local label=$1; shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $label"; else echo "FAIL  $label"; FAILED=1; fi
}
net() { wpa_cli -i "$W" get_network 0 "$1" 2>/dev/null | tail -1; }
# field value as wpa_supplicant holds it (text fields are quoted)
field_is() { [ "$(net "$1")" = "$2" ]; }
# Writes the Wi-Fi connection with YaST's code: ruby hash of attributes
write_wifi() {
  ruby -e '
    require "yast"; require "y2network/config"; require "y2network/config_writer"
    require "y2network/connection_config/wireless"
    Yast.import "Lan"
    old = Y2Network::Config.from(:ifupdown).config
    cfg = old.copy
    conn = cfg.connections.by_name(ARGV[0])
    attrs = eval(ARGV[1])
    conn.bootproto = Y2Network::BootProtocol::NONE
    conn.keys = []; conn.wpa_psk = ""
    attrs.each { |k, v| conn.public_send("#{k}=", v) }
    Yast::Lan.write_only = true
    Y2Network::ConfigWriter.for(:ifupdown).write(cfg, old, only: [:connections])
  ' "$W" "$1"
}
apply() {
  ifdown "$W" >/dev/null 2>&1
  pkill -f "wpa_supplicant.*$W" 2>/dev/null; sleep 1
  ifup "$W" > /tmp/ifup-wifi.log 2>&1
  local rc=$?
  sleep 2
  return $rc
}
no_fail() { ! grep -qiE 'FAIL|invalid|error' /tmp/ifup-wifi.log; }

mkdir -p "$BACKUP"; cp -a "$F" "$BACKUP/"
mkdir -p /etc/wifi-test && touch /etc/wifi-test/ca.pem /etc/wifi-test/alice.crt /etc/wifi-test/alice.key

echo "===== Sans chiffrement"
write_wifi '{essid: "yast-test-open", auth_mode: :none}'
check "ifup sans erreur" apply; check "wpa_cli: aucune erreur" no_fail
check "ssid" field_is ssid '"yast-test-open"'
check "key_mgmt NONE" field_is key_mgmt 'NONE'

echo "===== WEP partagé (clé hexadécimale + clé ASCII s:)"
write_wifi '{essid: "yast-test-wep", auth_mode: :shared, keys: ["01-23-45-67-89", "s:abcde"], default_key: 1}'
check "ifup sans erreur" apply; check "wpa_cli: aucune erreur" no_fail
check "auth_alg SHARED" field_is auth_alg 'SHARED'
check "wep_tx_keyidx 1" field_is wep_tx_keyidx '1'
check "clés WEP acceptées (2 lignes wpa-wep-key)" sh -c "[ \$(grep -c 'wpa-wep-key[0-9]' $F) = 2 ]"

echo "===== WPA-EAP PEAP / MSCHAPv2"
write_wifi '{essid: "yast-test-peap", auth_mode: :eap, eap_mode: "PEAP", eap_auth: "mschapv2", wpa_identity: "alice", wpa_password: "test-only", ca_cert: "/etc/wifi-test/ca.pem"}'
check "ifup sans erreur" apply; check "wpa_cli: aucune erreur" no_fail
check "key_mgmt WPA-EAP" field_is key_mgmt 'WPA-EAP'
check "eap PEAP" field_is eap 'PEAP'
check "identity alice" field_is identity '"alice"'
check "phase2 auth=MSCHAPV2" field_is phase2 '"auth=MSCHAPV2"'
check "ca_cert" field_is ca_cert '"/etc/wifi-test/ca.pem"'

echo "===== WPA-EAP TTLS / PAP + identité anonyme"
write_wifi '{essid: "yast-test-ttls", auth_mode: :eap, eap_mode: "TTLS", eap_auth: "pap", wpa_identity: "alice", wpa_anonymous_identity: "anonymous", wpa_password: "test-only"}'
check "ifup sans erreur" apply; check "wpa_cli: aucune erreur" no_fail
check "eap TTLS" field_is eap 'TTLS'
check "anonymous_identity" field_is anonymous_identity '"anonymous"'
check "phase2 auth=PAP" field_is phase2 '"auth=PAP"'

echo "===== WPA-EAP TLS (certificat et clé client)"
write_wifi '{essid: "yast-test-tls", auth_mode: :eap, eap_mode: "TLS", wpa_identity: "alice", client_cert: "/etc/wifi-test/alice.crt", client_key: "/etc/wifi-test/alice.key", client_key_password: "test-only"}'
check "ifup sans erreur" apply; check "wpa_cli: aucune erreur" no_fail
check "eap TLS" field_is eap 'TLS'
check "client_cert" field_is client_cert '"/etc/wifi-test/alice.crt"'
check "private_key" field_is private_key '"/etc/wifi-test/alice.key"'

echo "===== Ad-hoc, canal 6, point d'accès, mode de scan"
write_wifi '{essid: "yast-test-adhoc", auth_mode: :none, mode: "ad-hoc", channel: 6, ap: "02:11:22:33:44:55", ap_scanmode: 2}'
check "ifup sans erreur" apply; check "wpa_cli: aucune erreur" no_fail
check "mode 1 (ad-hoc)" field_is mode '1'
check "frequency 2437 (canal 6)" field_is frequency '2437'
check "bssid" field_is bssid '02:11:22:33:44:55'

echo "===== Relecture par YaST de la dernière configuration"
check "YaST relit ad-hoc / canal 6" ruby -e '
  require "yast"; require "y2network/config"
  c = Y2Network::Config.from(:ifupdown).config.connections.by_name(ARGV[0])
  exit(c.mode == "ad-hoc" && c.channel == 6 && c.ap_scanmode == 2 ? 0 : 1)' "$W"

echo "===== Remise de la configuration Wi-Fi d'origine"
cp -a "$BACKUP/$W" "$F"
rm -rf /etc/wifi-test
apply
check "reconnecté au vrai réseau" sh -c "iw dev $W link | grep -q Connected"
check "adresse IPv4 obtenue" sh -c "sleep 5; ip -4 -br a show $W | grep -q '192.168.1.'"
exit $FAILED
