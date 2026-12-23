#!/bin/sh
set -e

: "${HOST_IP:?HOST_IP must be set in .env}"
: "${POSTGRES_DB:?POSTGRES_DB must be set}"
: "${POSTGRES_USER:?POSTGRES_USER must be set}"
: "${POSTGRES_PASSWORD:?POSTGRES_PASSWORD must be set}"

VARS='${HOST_IP} ${POSTGRES_DB} ${POSTGRES_USER} ${POSTGRES_PASSWORD} ${SIP_PASSWORD_1001} ${SIP_PASSWORD_1002} ${SIP_PASSWORD_1003} ${SIP_PASSWORD_2001}'

# Overlay our configs on top of the distro defaults
cp /etc/asterisk-src/*.conf /etc/asterisk/
for t in /etc/asterisk-src/*.template; do
  envsubst "$VARS" < "$t" > "/etc/asterisk/$(basename "$t" .template)"
done
envsubst "$VARS" < /etc/odbc.ini.template > /etc/odbc.ini
chown -R asterisk:asterisk /etc/asterisk

mkdir -p /var/spool/asterisk/monitor
chown asterisk:asterisk /var/spool/asterisk/monitor 2>/dev/null || true
chmod 0777 /var/spool/asterisk/monitor 2>/dev/null || true

echo "Starting Asterisk (HOST_IP=${HOST_IP})"
exec asterisk -f -c -vvv -U asterisk -G asterisk
