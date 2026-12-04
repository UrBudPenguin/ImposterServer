FROM caddy:2 AS caddy

FROM node:22-bookworm-slim

COPY --from=caddy /usr/bin/caddy /usr/bin/caddy

ENV DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    PORT=10000

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates libssl3 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt

COPY --chown=node:node publish/ /opt/impostor/
COPY --chown=node:node config.json /opt/impostor/config.json
COPY --chown=node:node bridge/ /opt/impostor-bridge/
COPY render.Caddyfile /etc/caddy/Caddyfile
COPY render-entrypoint.sh /usr/local/bin/render-entrypoint

RUN chmod +x /opt/impostor/Impostor.Server /usr/local/bin/render-entrypoint \
    && npm ci --prefix /opt/impostor-bridge --omit=dev --no-audit --no-fund \
    && mkdir -p /home/node/.config /home/node/.local/share \
    && chown -R node:node /opt/impostor /opt/impostor-bridge /home/node

USER node

EXPOSE 10000

ENTRYPOINT ["/usr/local/bin/render-entrypoint"]
