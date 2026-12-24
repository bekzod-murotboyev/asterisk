#!/bin/sh
set -e

: "${HOST_IP:?HOST_IP must be set in .env}"
: "${POSTGRES_DB:?POSTGRES_DB must be set}"
: "${POSTGRES_USER:?POSTGRES_USER must be set}"
: "${POSTGRES_PASSWORD:?POSTGRES_PASSWORD must be set}"

export CONTAINER_IP="$(hostname -i | awk '{print $1}')"
export POSTGRES_PORT="${POSTGRES_PORT:-5432}"
export ARI_USER="${ARI_USER:-asterisk}"
export ARI_PASSWORD="${ARI_PASSWORD:-change_me_ari}"
export ARI_ALLOWED_ORIGINS="${ARI_ALLOWED_ORIGINS:-*}"

VARS='${HOST_IP} ${CONTAINER_IP} ${POSTGRES_DB} ${POSTGRES_USER} ${POSTGRES_PASSWORD} ${POSTGRES_PORT} ${ARI_USER} ${ARI_PASSWORD} ${ARI_ALLOWED_ORIGINS}'

# Overlay our configs on top of the distro defaults
cp /etc/asterisk-src/*.conf /etc/asterisk/
for t in /etc/asterisk-src/*.template; do
  envsubst "$VARS" < "$t" > "/etc/asterisk/$(basename "$t" .template)"
done
envsubst "$VARS" < /etc/odbc.ini.template > /etc/odbc.ini

# Generate a self-signed TLS cert for WSS when missing or when HOST_IP changes
KEY_DIR=/etc/asterisk/keys
mkdir -p "$KEY_DIR"
if [ ! -f "$KEY_DIR/asterisk.pem" ] || [ ! -f "$KEY_DIR/asterisk.key" ] || [ "$(cat "$KEY_DIR/.host_ip" 2>/dev/null)" != "$HOST_IP" ]; then
  echo "Generating self-signed TLS certificate for HOST_IP=${HOST_IP}..."
  openssl req -x509 -newkey rsa:2048 -nodes -days 825 \
    -keyout "$KEY_DIR/asterisk.key" \
    -out "$KEY_DIR/asterisk.pem" \
    -subj "/CN=${HOST_IP}" \
    -addext "subjectAltName=IP:${HOST_IP},IP:127.0.0.1,DNS:localhost" \
    2>/dev/null
  printf '%s' "$HOST_IP" > "$KEY_DIR/.host_ip"
fi
chmod 600 "$KEY_DIR/asterisk.key"
chown -R asterisk:asterisk /etc/asterisk

mkdir -p /var/spool/asterisk/monitor
chown asterisk:asterisk /var/spool/asterisk/monitor 2>/dev/null || true
chmod 0777 /var/spool/asterisk/monitor 2>/dev/null || true

echo "Starting Asterisk (HOST_IP=${HOST_IP}, CONTAINER_IP=${CONTAINER_IP})"
exec asterisk -f -c -vvv -U asterisk -G asterisk
