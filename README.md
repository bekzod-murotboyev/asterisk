# Local Asterisk Call Center (Docker Compose)

Asterisk 20 LTS + PostgreSQL 16 running in Docker. You get an IVR, two ACD queues, agent login and pause codes, automatic call recording, and SQL-queryable CDR and queue logs. Built natively for Apple Silicon (also works on amd64).

## Quick start

```bash
cp .env.example .env              # then set HOST_IP to your Mac's LAN IP
ipconfig getifaddr en0            # shows your LAN IP
docker compose up -d --build
docker compose logs -f asterisk   # live Asterisk console output
```

> If your machine only has the standalone binary, use `docker-compose` instead of `docker compose`.
> If `HOST_IP` changes (for example, you join a new Wi-Fi network), update `.env` and run `docker compose up -d`.

## Extensions & feature codes

SIP extensions are managed **dynamically in PostgreSQL** via Asterisk Realtime Architecture (ARA) — changes take effect immediately with no Asterisk reload or restart. Any provisioned numeric extension can be dialed directly from `[from-internal]`.

| Number | What |
|---|---|
| `<ext>` | Dynamic SIP / WebRTC extensions provisioned in PostgreSQL |
| 5000 | Inbound IVR: press **1** for Sales, **2** for Support |
| 6001 / 6002 | Sales / Support queue (direct) |
| `*43` | Echo test (check two-way audio) |
| `*45` | Agent login/logout toggle: **both** queues |
| `*451` / `*452` | Login/logout toggle: sales only / support only |
| `*46` | Pause/unpause toggle (all queues) |

Queues use the `rrmemory` strategy with a 20 s ring timeout, 10 s wrap-up, and Music on Hold. Dynamic members persist across restarts.

## Managing extensions dynamically (PostgreSQL ARA & ARI)

The database starts with no pre-provisioned SIP accounts. External apps can manage extensions either:
- **Directly in PostgreSQL** using the SQL helpers below (or writing to `ps_aors`, `ps_auths`, `ps_endpoints`), or
- **Over HTTP/REST via ARI** — see [docs/ari-extensions.md](docs/ari-extensions.md) for full `curl` examples covering extension CRUD, live endpoint monitoring, call origination, and WebSocket events.

```sql
-- Create or update a WebRTC extension (default: webrtc=true, opus/ulaw/alaw, DTLS)
SELECT upsert_extension('1001', 'agent1001pass', 'Agent 1001');

-- Create or update a standard UDP/TCP SIP softphone extension (webrtc=false, ulaw/alaw/gsm)
SELECT upsert_extension('1002', 'agent1002pass', 'Agent 1002', FALSE);

-- Or pass a pre-computed MD5 digest (md5('1003:asterisk:secret')) without sending plaintext to SQL
SELECT upsert_extension('1003', NULL, 'Agent 1003', TRUE, 1, 'asterisk', 'from-internal', '<32-char-md5>');

-- List extensions and live registration status (from ps_contacts)
SELECT * FROM v_extensions;

-- Remove an extension and its active contacts
SELECT delete_extension('1001');
```

> **Upgrading an existing database volume:** PostgreSQL only runs `postgres/init/*.sql` on a fresh volume. To apply the ARA schema to an existing container without wiping `cdr` / `queue_log`:
> ```bash
> docker compose exec -T postgres psql -U asterisk -d asterisk < postgres/init/02-pjsip-realtime.sql
> ```

## Softphone / WebRTC setup (Zoiper, Linphone, MicroSIP, SIP.js…)

| Field | Value |
|---|---|
| Domain / Server | `HOST_IP` (e.g. `100.68.1.149`), port `5060` (UDP/TCP) or `8088`/`8089` (WS/WSS) |
| Username / Auth ID | Extension ID created in PostgreSQL (e.g. `1001`) |
| Password | Password passed to `upsert_extension(...)` |
| Transport | UDP/TCP (set `p_webrtc => FALSE`) or WS/WSS (set `p_webrtc => TRUE`) |
| Codecs | WebRTC: Opus / G.711; Standard SIP: G.711 µ-law / A-law / GSM |

**Try it:** create `1001` and `2001` via `upsert_extension(...)`, register both clients, dial `*43` (echo) and `*45` (log in) from `1001`, then dial `5000` and press `1` from `2001`. `1001` rings.

## Call recordings

Calls through the queues (and direct internal calls) are recorded in **stereo** (8 kHz, 16-bit PCM WAV; **Left = caller**, **Right = agent/callee**) using `MixMonitor`, starting when the call is bridged:

```
recordings/YYYY/MM/DD/<queue|internal>-HHMMSS-<callerid>-<uniqueid>.wav
```

On hangup, `/usr/local/bin/mix-stereo.sh` merges the caller (`-in.wav`) and agent (`-out.wav`) legs with `sox -M`, atomically replaces the `.wav` file, and removes the temporary leg files (falling back to mono if merging fails). The relative path is saved in `cdr.recordingfile`.

## Custom IVR greeting

Put `asterisk/sounds/ivr-greeting.wav` (8 kHz, mono, 16-bit) and the IVR plays it automatically. See `asterisk/sounds/README.txt`.

## Database (PostgreSQL, `localhost:${POSTGRES_PORT}` — default `5432`, user/db from `.env`)

Set `POSTGRES_PORT` in `.env` and run `docker compose up -d` to change both the host-published port and the internal PostgreSQL / Asterisk ODBC port.

```bash
docker compose exec postgres psql -U asterisk -d asterisk
```

```sql
-- Recent calls with recordings
SELECT calldate, src, dst, disposition, billsec, userfield, recordingfile
FROM cdr ORDER BY id DESC LIMIT 20;

-- Queue events (ENTERQUEUE, CONNECT, COMPLETECALLER/AGENT, ABANDON, ADDMEMBER, PAUSE…)
SELECT time, callid, queuename, agent, event, data1, data2, data3
FROM queue_log ORDER BY id DESC LIMIT 50;

-- Daily per-queue stats
SELECT * FROM queue_daily_stats ORDER BY day DESC;
```

## Useful Asterisk CLI

```bash
docker compose exec asterisk asterisk -rvvv          # interactive CLI
docker compose exec asterisk asterisk -rx "pjsip show contacts"
docker compose exec asterisk asterisk -rx "queue show"
docker compose exec asterisk asterisk -rx "core show channels"
docker compose exec asterisk asterisk -rx "dialplan reload"   # after editing extensions.conf
docker compose restart asterisk                                 # after editing pjsip/queues/.env
```

## Smoke test (no softphones)

```bash
sh scripts/smoke-test.sh
```

The script simulates an agent login toggle, an IVR call that is answered by a simulated agent, and an IVR timeout. It then prints the CDR rows, the `queue_log` rows, and the recordings.

## Layout

```
docker-compose.yml        services: postgres, asterisk
asterisk/Dockerfile       Ubuntu 24.04 + Asterisk 20 + unixODBC/psqlODBC + sox
asterisk/entrypoint.sh    renders *.template with .env, starts Asterisk
asterisk/mix-stereo.sh    merges MixMonitor caller/agent legs into stereo WAV
asterisk/config/          pjsip, extensions, queues, rtp, odbc, cdr, logger, modules
asterisk/sounds/          custom prompts (mounted as sounds/custom)
postgres/init/            cdr + queue_log schema, stats view
recordings/               MixMonitor output (gitignored)
```

## Troubleshooting

- **No audio / one-way audio:** `HOST_IP` must be your Mac's current LAN IP. RTP uses UDP 10000–10020 (about 10 concurrent calls). To raise the limit, widen the range in both `rtp.conf` and `docker-compose.yml`.
- **Softphone won't register:** check the password in `.env`, then run `pjsip show endpoints`. Also allow incoming connections for Docker in the macOS firewall.
- **Port 5060 in use:** another SIP app is running on the Mac. Quit it, or change the published port.
