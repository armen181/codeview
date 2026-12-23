#!/usr/bin/env bash
# Tests breaks of the VPN's connection on a phone, without a real VPN: a
# throwaway OpenVPN server with a page behind it, and a relay that cuts the
# connection when the test says so (integration_test/suite/vpn_break_test.dart).
#   tool/vpn_test/run.sh <device_id>
#
# The server runs in its own network space (unshare, no root); the phone
# reaches the relay over the USB cable (adb reverse). Needs openvpn, openssl
# and python3. Certificates are made anew each time and deleted at the end.
# KEEP_LOGS=<folder> keeps the logs.
set -euo pipefail
DEVICE_ID="${1:?usage: tool/vpn_test/run.sh <device_id>}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ADB="${ADB:-$HOME/Android/Sdk/platform-tools/adb}"
COPY=com.codeview.codeview.test
D="$(mktemp -d)"
pids=()
cleanup() {
  [ ${#pids[@]} -eq 0 ] || kill "${pids[@]}" 2>/dev/null || true
  "$ADB" -s "$DEVICE_ID" reverse --remove tcp:21195 >/dev/null 2>&1 || true
  "$ADB" -s "$DEVICE_ID" reverse --remove tcp:21196 >/dev/null 2>&1 || true
  [ -z "${KEEP_LOGS:-}" ] || cp "$D"/*.log "$KEEP_LOGS"/ || true
  rm -r "$D"
}
trap cleanup EXIT

new_key() {
  openssl req "$@" -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    2>/dev/null
}
new_key -x509 -keyout "$D/ca.key" -out "$D/ca.crt" -days 2 \
  -subj "/CN=codeview-test-ca"
for n in server client; do
  new_key -keyout "$D/$n.key" -out "$D/$n.csr" -subj "/CN=codeview-test-$n"
  printf 'extendedKeyUsage=%sAuth\nkeyUsage=digitalSignature\n' "$n" \
    >"$D/$n.ext"
  openssl x509 -req -in "$D/$n.csr" -CA "$D/ca.crt" -CAkey "$D/ca.key" \
    -CAcreateserial -out "$D/$n.crt" -days 2 -extfile "$D/$n.ext" 2>/dev/null
done
cat >"$D/server.conf" <<CONF
dev tun9
local 127.0.0.1
port 21194
proto tcp-server
topology subnet
server 10.99.7.0 255.255.255.0
ca $D/ca.crt
cert $D/server.crt
key $D/server.key
dh none
keepalive 10 60
disable-dco
verb 3
CONF
cat >"$D/client.ovpn" <<CONF
client
dev tun
proto tcp-client
remote 127.0.0.1 21195
nobind
remote-cert-tls server
<ca>
$(cat "$D/ca.crt")
</ca>
<cert>
$(cat "$D/client.crt")
</cert>
<key>
$(cat "$D/client.key")
</key>
CONF
touch "$D/hits.log"
unshare -Urn python3 "$HERE/inside.py" "$D" >"$D/inside.log" 2>&1 &
pids+=($!)
python3 "$HERE/relay.py" "$D" >"$D/relay-out.log" 2>&1 &
pids+=($!)
"$ADB" -s "$DEVICE_ID" reverse tcp:21195 tcp:21195 >/dev/null
"$ADB" -s "$DEVICE_ID" reverse tcp:21196 tcp:21196 >/dev/null

# Android asks "allow this VPN?" once per app: answered here for the COPY,
# as soon as the test run has installed it.
(
  for _ in $(seq 600); do
    "$ADB" -s "$DEVICE_ID" shell appops set "$COPY" ACTIVATE_VPN allow || true
    sleep 1
  done
) >/dev/null 2>&1 &
pids+=($!)

"$HERE/../device_test.sh" "$DEVICE_ID" \
  integration_test/suite/vpn_break_test.dart \
  --dart-define=VPN_TEST_CONTROL=http://127.0.0.1:21196
