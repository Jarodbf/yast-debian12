#!/bin/bash
# Step 6 — checks that wpa_supplicant (Debian package wpasupplicant) accepts the
# Wi-Fi options written by YaST: each configuration is written by the YaST code
# on the real Wi-Fi card, applied by ifup, then read back with wpa_cli.
# The "yast-test-…" networks do not exist: only the handling of the settings
# is checked (no association). The original Wi-Fi configuration is saved and
# then put back (reconnection to the real network).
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

echo "===== No encryption"
write_wifi '{essid: "yast-test-open", auth_mode: :none}'
check "ifup without error" apply; check "wpa_cli: no error" no_fail
check "ssid" field_is ssid '"yast-test-open"'
check "key_mgmt NONE" field_is key_mgmt 'NONE'

echo "===== Shared WEP (hexadecimal key + ASCII s: key)"
write_wifi '{essid: "yast-test-wep", auth_mode: :shared, keys: ["01-23-45-67-89", "s:abcde"], default_key: 1}'
check "ifup without error" apply; check "wpa_cli: no error" no_fail
check "auth_alg SHARED" field_is auth_alg 'SHARED'
check "wep_tx_keyidx 1" field_is wep_tx_keyidx '1'
check "WEP keys accepted (2 wpa-wep-key lines)" sh -c "[ \$(grep -c 'wpa-wep-key[0-9]' $F) = 2 ]"

echo "===== WPA-EAP PEAP / MSCHAPv2"
write_wifi '{essid: "yast-test-peap", auth_mode: :eap, eap_mode: "PEAP", eap_auth: "mschapv2", wpa_identity: "alice", wpa_password: "test-only", ca_cert: "/etc/wifi-test/ca.pem"}'
check "ifup without error" apply; check "wpa_cli: no error" no_fail
check "key_mgmt WPA-EAP" field_is key_mgmt 'WPA-EAP'
check "eap PEAP" field_is eap 'PEAP'
check "identity alice" field_is identity '"alice"'
check "phase2 auth=MSCHAPV2" field_is phase2 '"auth=MSCHAPV2"'
check "ca_cert" field_is ca_cert '"/etc/wifi-test/ca.pem"'

echo "===== WPA-EAP TTLS / PAP + anonymous identity"
write_wifi '{essid: "yast-test-ttls", auth_mode: :eap, eap_mode: "TTLS", eap_auth: "pap", wpa_identity: "alice", wpa_anonymous_identity: "anonymous", wpa_password: "test-only"}'
check "ifup without error" apply; check "wpa_cli: no error" no_fail
check "eap TTLS" field_is eap 'TTLS'
check "anonymous_identity" field_is anonymous_identity '"anonymous"'
check "phase2 auth=PAP" field_is phase2 '"auth=PAP"'

echo "===== WPA-EAP TLS (client certificate and key)"
write_wifi '{essid: "yast-test-tls", auth_mode: :eap, eap_mode: "TLS", wpa_identity: "alice", client_cert: "/etc/wifi-test/alice.crt", client_key: "/etc/wifi-test/alice.key", client_key_password: "test-only"}'
check "ifup without error" apply; check "wpa_cli: no error" no_fail
check "eap TLS" field_is eap 'TLS'
check "client_cert" field_is client_cert '"/etc/wifi-test/alice.crt"'
check "private_key" field_is private_key '"/etc/wifi-test/alice.key"'

echo "===== Ad-hoc, channel 6, access point, scan mode"
write_wifi '{essid: "yast-test-adhoc", auth_mode: :none, mode: "ad-hoc", channel: 6, ap: "02:11:22:33:44:55", ap_scanmode: 2}'
check "ifup without error" apply; check "wpa_cli: no error" no_fail
check "mode 1 (ad-hoc)" field_is mode '1'
check "frequency 2437 (channel 6)" field_is frequency '2437'
check "bssid" field_is bssid '02:11:22:33:44:55'

echo "===== YaST reads the last configuration back"
check "YaST reads ad-hoc / channel 6 back" ruby -e '
  require "yast"; require "y2network/config"
  c = Y2Network::Config.from(:ifupdown).config.connections.by_name(ARGV[0])
  exit(c.mode == "ad-hoc" && c.channel == 6 && c.ap_scanmode == 2 ? 0 : 1)' "$W"

echo "===== Original Wi-Fi configuration put back"
cp -a "$BACKUP/$W" "$F"
rm -rf /etc/wifi-test
apply
check "reconnected to the real network" sh -c "iw dev $W link | grep -q Connected"
check "IPv4 address obtained" sh -c "sleep 5; ip -4 -br a show $W | grep -q '192.168.1.'"
exit $FAILED
