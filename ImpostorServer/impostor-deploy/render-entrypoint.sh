#!/usr/bin/env bash
set -euo pipefail

export PORT="${PORT:-10000}"

cd /opt/impostor
./Impostor.Server &
impostor_pid=$!

cd /opt/impostor-bridge
WS_HOST=127.0.0.1 WS_PORT=22030 GAME_HOST=127.0.0.1 GAME_PORT=22023 \
	node bridge.js &
bridge_pid=$!

caddy run --config /etc/caddy/Caddyfile --adapter caddyfile &
caddy_pid=$!

cleanup() {
	trap - EXIT INT TERM
	kill "$impostor_pid" "$bridge_pid" "$caddy_pid" 2>/dev/null || true
	wait "$impostor_pid" "$bridge_pid" "$caddy_pid" 2>/dev/null || true
}

trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

set +e
wait -n "$impostor_pid" "$bridge_pid" "$caddy_pid"
status=$?
set -e

if [ "$status" -eq 0 ]; then
	status=1
fi

exit "$status"
