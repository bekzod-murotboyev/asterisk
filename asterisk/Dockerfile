FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      asterisk \
      asterisk-core-sounds-en-wav \
      asterisk-moh-opsound-wav \
      unixodbc \
      odbc-postgresql \
      gettext-base \
      openssl \
      postgresql-client \
      ca-certificates \
      tzdata \
      sox \
 && rm -rf /var/lib/apt/lists/*

# Register the PostgreSQL Unicode ODBC driver (path differs between arm64/amd64)
RUN DRV="$(find /usr/lib -name psqlodbcw.so | head -n1)" \
 && test -n "$DRV" \
 && printf '[PostgreSQL Unicode]\nDescription=PostgreSQL ODBC driver (Unicode)\nDriver=%s\nFileUsage=1\n' "$DRV" > /etc/odbcinst.ini

COPY odbc/odbc.ini.template /etc/odbc.ini.template
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY mix-stereo.sh /usr/local/bin/mix-stereo.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/mix-stereo.sh

EXPOSE 5060/udp 5060/tcp 8088/tcp 8089/tcp 10000-10020/udp

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
