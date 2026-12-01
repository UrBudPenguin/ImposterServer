# Deploying the merged Impostor server to the new VPS

For the Render Docker deployment, use the self-contained bundle and steps in
[ImpostorServer/impostor-deploy/DEPLOY.md](./ImpostorServer/impostor-deploy/DEPLOY.md#deploy-to-render).

Target: `impostor.racialequityleadership.com` → `172.245.119.131` (Cloudflare, proxied).
Same box as the schedule1 relay; this follows the same pattern (Caddy in front, services on
loopback, Caddyfile spliced between markers with backup + validate).

```
browsers --wss--> Caddy :443 --/game*--> bridge :22030 (loopback) --udp--> Impostor :22023 (loopback)
                             --else----> Impostor HTTP :22023/tcp (loopback)   (/api/user, /api/games, /api/progression, ...)
```

Nothing but 80/443 needs to be reachable from outside, same as the old server (which
exposed only 443). UDP 22023 is bound to 127.0.0.1 and only the bridge talks to it.

## Contents

| file | |
|---|---|
| `publish/` | `dotnet publish -c Release -r linux-x64 --self-contained` of `Impostor-merged` (commit `1dfc01e`), 340 files, ~98 MB |
| `config.json` | the fork's config with `PublicIp` = new box, `Server.ListenIp` = 127.0.0.1, `BanIpFromGame` = false (see below) |
| `bridge/bridge.js` | `Tools/ws-udp-bridge/bridge.js` from the AmongUs project + a `WS_HOST` bind knob |
| `impostor.service`, `impostor-bridge.service` | systemd units, both run as the `impostor` system user |
| `impostor.caddy` | the site block spliced into `/etc/caddy/Caddyfile` |
| `bootstrap.sh` | installs Node/Caddy if missing, deploys everything, validates Caddy, verifies end to end |
| `check.sh` | per-hop diagnostics |

`BanIpFromGame` is off because every player reaches Impostor from 127.0.0.1 through the
bridge; a single ban would have blocked the whole lobby from rejoining.

## Deploy (from this Windows machine)

```bash
scp -r C:/Users/NotRexed/Desktop/Impostor-merged/deploy root@172.245.119.131:~/impostor-deploy
```

```bash
ssh root@172.245.119.131 'bash ~/impostor-deploy/bootstrap.sh'
```

The last line bootstrap prints is the exact `cp` that restores the previous Caddyfile.

## Verify

```bash
ssh root@172.245.119.131 'bash ~/impostor-deploy/check.sh'
```

Want: `101` on the `/game/` probes and a non-000/non-5xx code on `POST /api/user`.

## Update later

Re-run `dotnet publish` into `deploy/publish`, then the same `scp` + `bootstrap.sh`.
Both services are restarted, which drops live games.

## Client side

The client was pointed at the new host on 2026-09-12 (`BackendEndpoints.cs`, `EOSManager.cs`,
`ServerManager.cs` — 8 occurrences of the host string). `ServerManager.WsBridgeUrl` derives
`wss://<host>/game/` from the same string. The WebGL build must be rebuilt: the old host is
baked into `AmongUsWeb/Build/AmongUsWeb.data`.

Deploy server and client together: the merged server uses upstream's game-code alphabet and
packed role-option count, and the client was changed to match (`GameCode.cs`,
`RoleOptionsCollectionV10.cs`). An old client against this server (or vice versa) shows
different room codes for the same lobby and mis-parses role options.
