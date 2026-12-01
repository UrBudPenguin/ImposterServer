#!/usr/bin/env bash
# Diagnose the path layer by layer, so a failure says WHICH hop is broken.
# Run as root on the VPS:  bash ~/impostor-deploy/check.sh
set -uo pipefail
DOMAIN="impostor.racialequityleadership.com"
BODY='{"Puid":"","Username":"probe","ClientVersion":0,"Language":0}'

hs() {
  local out
  out=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 --http1.1 "$@" \
    -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
    -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==')
  case "$out" in [0-9][0-9][0-9]*) printf '%s' "${out:0:3}" ;; *) printf '000' ;; esac
}
verdict() {
  case "$1" in
    101) echo "  $2: $1  OK - upgraded" ;;
    426) echo "  $2: $1  refused the upgrade" ;;
    404) echo "  $2: $1  wrong route" ;;
    52[0-9]) echo "  $2: $1  Cloudflare could not reach the origin" ;;
    000) echo "  $2: --   no answer" ;;
    *)   echo "  $2: $1" ;;
  esac
}
post() { curl -s -o /dev/null -w '%{http_code}' --max-time 20 -X POST -H 'Content-Type: application/json' -d "$BODY" "$1"; }

echo "=== 1. bridge direct, loopback"
verdict "$(hs http://127.0.0.1:22030/game/)" "ws://127.0.0.1:22030/game/"
echo
echo "=== 2. Impostor HTTP direct, loopback"
echo "  POST http://127.0.0.1:22023/api/user -> $(post http://127.0.0.1:22023/api/user)"
echo
echo "=== 3. Caddy on this origin, Cloudflare bypassed"
verdict "$(hs --resolve "$DOMAIN:443:127.0.0.1" -k "https://$DOMAIN/game/")" "origin /game/"
echo
echo "=== 4. public path, through Cloudflare"
verdict "$(hs "https://$DOMAIN/game/")" "public /game/"
echo "  POST https://$DOMAIN/api/user -> $(post "https://$DOMAIN/api/user")"
echo
echo "=== 5. services"
echo "  impostor: $(systemctl is-active impostor)   bridge: $(systemctl is-active impostor-bridge)   caddy: $(systemctl is-active caddy)"
echo "  tcp listeners:"; ss -Hltnp 'sport = :22023 or sport = :22030' | sed 's/^/    /'
echo "  udp listeners:"; ss -Hlunp 'sport = :22023' | sed 's/^/    /'
echo
echo "recent impostor log:"; journalctl -u impostor -n 10 --no-pager | sed 's/^/  /'
echo
echo "recent bridge log:"; journalctl -u impostor-bridge -n 5 --no-pager | sed 's/^/  /'
