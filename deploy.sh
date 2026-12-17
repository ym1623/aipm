#!/usr/bin/env bash
# AIPM GitHub Intelligence — deploy script for the cf.codit.top deploy_repo tool.
#
# Contract:
#   Runs on the cf.codit.top server with cwd = repo checkout.
#   Env: APP_SLUG, APP_DIR, APP_PORT, SUBDOMAIN, FQDN, ZONE, DEPLOY_LOG,
#        CI=1, NONINTERACTIVE=1.
#   Exit 0 ONLY when the app is listening on 127.0.0.1:$APP_PORT and stays up.
#
# Runtime: Docker when available (matches the Dockerfile); otherwise native
# Node 20+ with a systemd unit. SQLite data lives in ./data (untracked).

set -euo pipefail

: "${APP_PORT:?APP_PORT is required}"
APP_SLUG="${APP_SLUG:-aipm}"
APP_DIR="${APP_DIR:-$PWD}"
cd "$APP_DIR"

log() { printf '[deploy] %s\n' "$*"; }

# --- 1. .env: create once from the example; never overwrite an existing one ---
if [ ! -f .env ]; then
  cp .env.example .env
  SECRET="$(openssl rand -hex 32 2>/dev/null || head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  printf 'PIPELINE_SECRET=%s\n' "$SECRET" >> .env
  log "created .env with a fresh PIPELINE_SECRET (DATA_MODE/AI_PROVIDER stay mock)"
fi
mkdir -p data

# --- 2. runtime ---------------------------------------------------------------
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  log "runtime: docker"

  docker build -t "${APP_SLUG}-app:latest" .
  docker rm -f "${APP_SLUG}-app" >/dev/null 2>&1 || true
  docker run -d \
    --name "${APP_SLUG}-app" \
    --restart unless-stopped \
    -p "127.0.0.1:${APP_PORT}:3000" \
    -e PORT=3000 \
    -v "${APP_DIR}/data:/app/data" \
    --env-file .env \
    "${APP_SLUG}-app:latest"

elif command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then
  NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
  if [ "$NODE_MAJOR" -lt 20 ]; then
    echo "[deploy] need Node >= 20, found $(node -v)" >&2
    exit 1
  fi
  log "runtime: native node $(node -v)"

  sed -i -E "s|^PORT=.*|PORT=${APP_PORT}|" .env
  sed -i -E "s|^DATABASE_PATH=.*|DATABASE_PATH=${APP_DIR}/data/aipm.db|" .env

  npm ci --no-audit --no-fund
  npm run build

  NODE_BIN="$(command -v node)"
  cat > "/etc/systemd/system/${APP_SLUG}.service" <<UNIT
[Unit]
Description=AIPM GitHub Intelligence (${FQDN:-$APP_SLUG})
After=network.target

[Service]
Type=simple
WorkingDirectory=${APP_DIR}
Environment=NODE_ENV=production
ExecStart=${NODE_BIN} ${APP_DIR}/server.mjs
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

  systemctl daemon-reload
  systemctl enable "${APP_SLUG}.service"
  systemctl restart "${APP_SLUG}.service"

else
  echo "[deploy] no usable runtime: need docker (with daemon) or node+npm" >&2
  exit 1
fi

# --- 3. wait until the app answers on 127.0.0.1:$APP_PORT ---------------------
log "waiting for http://127.0.0.1:${APP_PORT}/api/health"
for _ in $(seq 1 90); do
  if curl -fsS "http://127.0.0.1:${APP_PORT}/api/health" >/dev/null 2>&1; then
    log "app is healthy on 127.0.0.1:${APP_PORT}"
    exit 0
  fi
  sleep 1
done

echo "[deploy] app did not become healthy on 127.0.0.1:${APP_PORT} within 90s" >&2
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  docker logs --tail 40 "${APP_SLUG}-app" >&2 || true
else
  systemctl status "${APP_SLUG}.service" --no-pager -l >&2 || true
fi
exit 1
