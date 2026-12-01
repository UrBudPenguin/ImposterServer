#!/usr/bin/env bash
# One-shot VPS setup for the Impostor (Among Us) server + ws-udp bridge.
#
# Run as root ON THE VPS, from the uploaded deploy directory:
#
#   bash ~/impostor-deploy/bootstrap.sh
#
# Layout it produces:
#
#   browsers --wss--> Caddy :443 --/game*--> bridge :22030 (loopback) --udp--> Impostor :22023 (loopback)
#                                --else----> Impostor HTTP :22023/tcp (loopback)
#
# Impostor is a self-contained .NET publish (no runtime install needed). The bridge
# needs Node (installed if missing). The Caddyfile is EDITED, NOT REPLACED: the block
# is spliced in between markers, a timestamped backup is taken first, and the result
# is validated before Caddy is reloaded - the other sites on this box cannot be taken
# down by this script.
#
# Idempotent: re-running deploys the new files and restarts both services.
set -euo pipefail

DOMAIN="impostor.racialequityleadership.com"
SRVDIR="/opt/impostor"
BRIDGEDIR="/opt/impostor-bridge"
CADDYFILE="/etc/caddy/Caddyfile"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }
say() { printf '\n=== %s\n' "$1"; }

# --- preflight ---------------------------------------------------------------
say "preflight"
for f in publish/Impostor.Server publish/Impostor.Server.dll config.json bridge/bridge.js bridge/package.json \
         impostor.service impostor-bridge.service impostor.caddy; do
  [ -f "$HERE/$f" ] || { echo "missing $HERE/$f - upload the whole deploy directory" >&2; exit 1; }
done
myip=$(curl -fsS --max-time 10 https://api.ipify.org 2>/dev/null || echo '')
resolved=$(getent ahostsv4 "$DOMAIN" 2>/dev/null | awk '{print $1}' | sort -u | paste -sd, - || echo '')
echo "this host : ${myip:-unknown}"
echo "$DOMAIN -> ${resolved:-<nothing>}"
if [ -z "$resolved" ]; then
  echo "  WARNING: the name does not resolve. Add the DNS record first or Caddy cannot get a certificate."
elif [ -n "$myip" ] && ! printf '%s' "$resolved" | grep -q "$myip"; then
  echo "  (resolves elsewhere - expected while the record is proxied through Cloudflare)"
fi
# Both loopback listeners must be free (or already ours).
for port in 22023 22030; do
  if ss -Hltnup "sport = :$port" 2>/dev/null | grep -qv 'Impostor.Server\|node'; then
    echo "  WARNING: something else already listens on :$port"; ss -ltnup "sport = :$port"
  fi
done

# --- packages ----------------------------------------------------------------
say "packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates rsync >/dev/null
# .NET wants ICU unless told otherwise; the unit also sets the invariant switch as a fallback.
apt-get install -y -qq libicu-dev >/dev/null 2>&1 || true
if ! command -v caddy >/dev/null 2>&1; then
  echo "installing caddy"
  apt-get install -y -qq debian-keyring debian-archive-keyring apt-transport-https gnupg >/dev/null
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -qq && apt-get install -y -qq caddy >/dev/null
else
  echo "caddy already installed: $(caddy version | head -1)"
fi
if ! command -v node >/dev/null 2>&1; then
  echo "installing node 20"
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash - >/dev/null
  apt-get install -y -qq nodejs >/dev/null
else
  echo "node already installed: $(node --version)"
fi

# --- impostor ----------------------------------------------------------------
say "impostor server"
id -u impostor >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin impostor
mkdir -p "$SRVDIR"
# --delete keeps stale DLLs from a previous version from lingering; the runtime-created
# dirs are excluded so plugins and caches survive an update.
rsync -a --delete --exclude plugins --exclude libraries --exclude announcement-cache --exclude config.json "$HERE/publish/" "$SRVDIR/"
cp "$HERE/config.json" "$SRVDIR/config.json"
mkdir -p "$SRVDIR/plugins" "$SRVDIR/libraries" "$SRVDIR/announcement-cache"
chmod +x "$SRVDIR/Impostor.Server"
chown -R impostor:impostor "$SRVDIR"
cp "$HERE/impostor.service" /etc/systemd/system/
systemctl daemon-reload
systemctl enable impostor >/dev/null
systemctl restart impostor
sleep 2
systemctl is-active --quiet impostor || { echo "impostor failed to start:" >&2; journalctl -u impostor -n 30 --no-pager >&2; exit 1; }
echo "impostor: $(systemctl is-active impostor)"

# --- bridge ------------------------------------------------------------------
say "ws-udp bridge"
mkdir -p "$BRIDGEDIR"
cp "$HERE/bridge/bridge.js" "$HERE/bridge/package.json" "$BRIDGEDIR/"
( cd "$BRIDGEDIR" && npm install --omit=dev --no-audit --no-fund >/dev/null )
chown -R impostor:impostor "$BRIDGEDIR"
cp "$HERE/impostor-bridge.service" /etc/systemd/system/
systemctl daemon-reload
systemctl enable impostor-bridge >/dev/null
systemctl restart impostor-bridge
sleep 1
systemctl is-active --quiet impostor-bridge || { echo "bridge failed to start:" >&2; journalctl -u impostor-bridge -n 20 --no-pager >&2; exit 1; }
echo "bridge: $(systemctl is-active impostor-bridge)"

# --- caddy -------------------------------------------------------------------
say "caddy"
mkdir -p /etc/caddy
touch "$CADDYFILE"
backup="$CADDYFILE.bak.$(date +%s)"
cp "$CADDYFILE" "$backup"
echo "backed up existing config to $backup"
work=$(mktemp)
sed '/^# >>> impostor server/,/^# <<< impostor server/d' "$CADDYFILE" > "$work"
printf '%s\n\n' "$(cat "$work")" > "$CADDYFILE"
cat "$HERE/impostor.caddy" >> "$CADDYFILE"
rm -f "$work"
if ! caddy validate --config "$CADDYFILE" --adapter caddyfile; then
  echo "config did not validate - restoring $backup and leaving caddy alone" >&2
  cp "$backup" "$CADDYFILE"
  exit 1
fi
systemctl reload caddy || systemctl restart caddy
echo "caddy: $(systemctl is-active caddy)"

# --- verify ------------------------------------------------------------------
say "verify"
# --http1.1 is required: `Connection: Upgrade` is a forbidden header in HTTP/2 and
# curl drops it silently, so an h2 request arrives as a plain GET.
probe() {
  local out
  out=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 --http1.1 \
    -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
    -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' "$1")
  case "$out" in [0-9][0-9][0-9]*) printf '%s' "${out:0:3}" ;; *) printf '000' ;; esac
}
ws=$(probe "https://$DOMAIN/game/")
if [ "$ws" != "101" ]; then
  echo "first attempt: $ws - waiting 15s for the certificate"; sleep 15; ws=$(probe "https://$DOMAIN/game/")
fi
echo "wss://$DOMAIN/game/ -> $ws  (want 101)"
api=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 -X POST -H 'Content-Type: application/json' \
      -d '{"Puid":"","Username":"probe","ClientVersion":0,"Language":0}' "https://$DOMAIN/api/user" || echo 000)
echo "POST https://$DOMAIN/api/user -> $api  (a 2xx/4xx comes from Impostor and is fine; 000/502 is not)"
echo "udp 22023 listeners (Impostor): $(ss -Hlunp 'sport = :22023' | grep -c Impostor || true)"

say "other sites still up"
for h in schedule1.racialequityleadership.com howtofish.racialequityleadership.com; do
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "https://$h/" || echo 000)
  case "$code" in 000|5*) note="  <-- PROBLEM" ;; *) note="  ok" ;; esac
  echo "  https://$h/ -> $code$note"
done

say "done"
echo "logs:  journalctl -u impostor -f"
echo "       journalctl -u impostor-bridge -f"
echo "       journalctl -u caddy -f"
echo "revert caddy: cp $backup $CADDYFILE && systemctl reload caddy"
