# Managing Extensions via Asterisk REST Interface (ARI)

This guide explains how an external application can **monitor, control, and manage** PJSIP extensions over HTTP/WebSocket using **ARI** (`http://<HOST_IP>:8088/ari` or `https://<HOST_IP>:8089/ari`).

> **PostgreSQL ARA vs. ARI Push Configuration (important Asterisk 20 note):**
> - In this project's default **PostgreSQL ARA** setup (`sorcery.conf` → `realtime,ps_*`), **create/update/delete extensions in PostgreSQL** (`SELECT upsert_extension(...)` / `SELECT delete_extension(...)`), and use **ARI** for live endpoint monitoring (`/ari/endpoints`), call origination & control (`/ari/channels`), SIP messaging, and real-time WebSocket events (`/ari/events`). Changes made in PostgreSQL appear in ARI immediately with zero reloads.
> - Asterisk 20's `res_config_odbc` cannot `INSERT` into PostgreSQL `ps_endpoints` via ARI Push Config (`PUT /ari/asterisk/config/dynamic/res_pjsip/endpoint/{id}`) because it generates an unquoted `100rel` column name (PostgreSQL rejects unquoted identifiers starting with a digit). If you want ARI Push Config to manage extension CRUD directly instead of PostgreSQL, switch `sorcery.conf` from `realtime,ps_*` to `astdb` (Asterisk's local SQLite store):
>   ```ini
>   [res_pjsip]
>   endpoint/update=astdb,pjsip_endpoints
>   endpoint=astdb,pjsip_endpoints
>   auth/update=astdb,pjsip_auths
>   auth=astdb,pjsip_auths
>   aor/update=astdb,pjsip_aors
>   aor=astdb,pjsip_aors
>   ```

---

## 1. Setup & Authentication

ARI is configured via `asterisk/config/ari.conf.template` and `.env`:

```dotenv
ARI_USER=asterisk
ARI_PASSWORD=asterisk_password
ARI_ALLOWED_ORIGINS=*
```

> After editing `.env` or `ari.conf.template`, restart Asterisk (`docker compose up -d --build`).

Set shell variables used in all `curl` examples below:

```bash
export ARI_URL="http://127.0.0.1:8088/ari"   # or https://<HOST_IP>:8089/ari (add -k for self-signed cert)
export ARI_AUTH="asterisk:change_me_ari"
```

Verify ARI is reachable:

```bash
curl -sS -u "$ARI_AUTH" "$ARI_URL/asterisk/info"
```

---

## 2. Extension CRUD (ARI Dynamic / Push Configuration)

ARI manages PJSIP objects through:

```
PUT    /ari/asterisk/config/dynamic/res_pjsip/{objectType}/{id}
GET    /ari/asterisk/config/dynamic/res_pjsip/{objectType}/{id}
DELETE /ari/asterisk/config/dynamic/res_pjsip/{objectType}/{id}
```

Where `{objectType}` is `aor`, `auth`, or `endpoint`.

> **Creation / deletion order matters:**
> - **Create:** `aor` → `auth` → `endpoint`
> - **Delete:** `endpoint` → `auth` → `aor`

### Step A — Compute the MD5 credential

To avoid storing plaintext SIP passwords in `ps_auths`, compute `md5(username:realm:password)` (default realm is `asterisk`):

```bash
# macOS
MD5_CRED=$(printf '%s' '1001:asterisk:agent1001pass' | md5)

# Linux
MD5_CRED=$(printf '%s' '1001:asterisk:agent1001pass' | md5sum | awk '{print $1}')
```

### Step B — Create a WebRTC extension (`1001`)

#### 1. Create the AOR

```bash
curl -sS -u "$ARI_AUTH" -X PUT \
  -H "Content-Type: application/json" \
  "$ARI_URL/asterisk/config/dynamic/res_pjsip/aor/1001" \
  -d '{
    "fields": [
      { "attribute": "max_contacts",      "value": "1" },
      { "attribute": "remove_existing",   "value": "yes" },
      { "attribute": "qualify_frequency", "value": "30" },
      { "attribute": "qualify_timeout",   "value": "3.0" }
    ]
  }'
```

#### 2. Create the Auth (MD5)

```bash
curl -sS -u "$ARI_AUTH" -X PUT \
  -H "Content-Type: application/json" \
  "$ARI_URL/asterisk/config/dynamic/res_pjsip/auth/1001" \
  -d "{
    \"fields\": [
      { \"attribute\": \"auth_type\", \"value\": \"md5\" },
      { \"attribute\": \"username\",  \"value\": \"1001\" },
      { \"attribute\": \"realm\",     \"value\": \"asterisk\" },
      { \"attribute\": \"md5_cred\",  \"value\": \"${MD5_CRED}\" }
    ]
  }"
```

#### 3. Create the Endpoint (WebRTC profile)

```bash
curl -sS -u "$ARI_AUTH" -X PUT \
  -H "Content-Type: application/json" \
  "$ARI_URL/asterisk/config/dynamic/res_pjsip/endpoint/1001" \
  -d '{
    "fields": [
      { "attribute": "aors",                    "value": "1001" },
      { "attribute": "auth",                    "value": "1001" },
      { "attribute": "context",                 "value": "from-internal" },
      { "attribute": "callerid",                "value": "\"Agent 1001\" <1001>" },
      { "attribute": "disallow",                "value": "all" },
      { "attribute": "allow",                   "value": "opus,ulaw,alaw" },
      { "attribute": "webrtc",                  "value": "yes" },
      { "attribute": "dtls_auto_generate_cert", "value": "yes" },
      { "attribute": "direct_media",            "value": "no" },
      { "attribute": "rtp_symmetric",           "value": "yes" },
      { "attribute": "force_rport",             "value": "yes" },
      { "attribute": "rewrite_contact",         "value": "yes" },
      { "attribute": "dtmf_mode",               "value": "rfc4733" },
      { "attribute": "language",                "value": "en" },
      { "attribute": "device_state_busy_at",    "value": "1" }
    ]
  }'
```

### Standard UDP/TCP SIP softphone profile (`1002`)

Use the same `aor` and `auth` calls, and swap the WebRTC fields on the `endpoint`:

```bash
curl -sS -u "$ARI_AUTH" -X PUT \
  -H "Content-Type: application/json" \
  "$ARI_URL/asterisk/config/dynamic/res_pjsip/endpoint/1002" \
  -d '{
    "fields": [
      { "attribute": "aors",                    "value": "1002" },
      { "attribute": "auth",                    "value": "1002" },
      { "attribute": "context",                 "value": "from-internal" },
      { "attribute": "callerid",                "value": "\"Agent 1002\" <1002>" },
      { "attribute": "disallow",                "value": "all" },
      { "attribute": "allow",                   "value": "ulaw,alaw,gsm" },
      { "attribute": "webrtc",                  "value": "no" },
      { "attribute": "dtls_auto_generate_cert", "value": "no" },
      { "attribute": "direct_media",            "value": "no" },
      { "attribute": "rtp_symmetric",           "value": "yes" },
      { "attribute": "force_rport",             "value": "yes" },
      { "attribute": "rewrite_contact",         "value": "yes" },
      { "attribute": "dtmf_mode",               "value": "rfc4733" },
      { "attribute": "language",                "value": "en" },
      { "attribute": "device_state_busy_at",    "value": "1" }
    ]
  }'
```

### Read an extension's configuration

```bash
curl -sS -u "$ARI_AUTH" "$ARI_URL/asterisk/config/dynamic/res_pjsip/endpoint/1001"
curl -sS -u "$ARI_AUTH" "$ARI_URL/asterisk/config/dynamic/res_pjsip/auth/1001"
curl -sS -u "$ARI_AUTH" "$ARI_URL/asterisk/config/dynamic/res_pjsip/aor/1001"
```

### Update an extension

`PUT` is a **full replacement** of the object's fields — any omitted attribute resets to its Asterisk default. Always send the complete `fields` array (for example, to rotate a password, `PUT` the full `auth/1001` payload with the new `md5_cred`; to rename caller ID, `PUT` the full `endpoint/1001` payload).

### Delete an extension

Delete in reverse dependency order (`endpoint` → `auth` → `aor`):

```bash
curl -sS -u "$ARI_AUTH" -X DELETE "$ARI_URL/asterisk/config/dynamic/res_pjsip/endpoint/1001"
curl -sS -u "$ARI_AUTH" -X DELETE "$ARI_URL/asterisk/config/dynamic/res_pjsip/auth/1001"
curl -sS -u "$ARI_AUTH" -X DELETE "$ARI_URL/asterisk/config/dynamic/res_pjsip/aor/1001"
```

---

## 3. Live Endpoint Monitoring & Status

Use `/ari/endpoints` to inspect live registration state and active channels across all provisioned extensions.

### List all endpoints

```bash
# Recommended: always returns 200 OK ([] when no extensions exist yet)
curl -sS -u "$ARI_AUTH" "$ARI_URL/endpoints"

# Filtered by tech (NOTE: returns 404 "No Endpoints found - invalid tech PJSIP" when 0 endpoints exist)
curl -sS -u "$ARI_AUTH" "$ARI_URL/endpoints/PJSIP"
```

Example response:

```json
[
  {
    "technology": "PJSIP",
    "resource": "1001",
    "state": "online",
    "channel_ids": []
  },
  {
    "technology": "PJSIP",
    "resource": "1002",
    "state": "offline",
    "channel_ids": []
  }
]
```

### Inspect a single endpoint

```bash
curl -sS -u "$ARI_AUTH" "$ARI_URL/endpoints/PJSIP/1001"
```

- `state`: `"online"` (at least one registered contact), `"offline"` (not registered), or `"unknown"`.
- `channel_ids`: array of active channel IDs currently on this extension (non-empty means the extension is on a call).

> For detailed contact metadata (IP `via_addr`, `user_agent`, `expiration_time`), query the PostgreSQL view `SELECT * FROM v_extensions;` or `ps_contacts`.

---

## 4. Call Control for Extensions

### Originate a call (click-to-dial)

Ring extension `1001`, and once answered, connect it to extension `1002` (or `5000` for IVR / `6001` for Sales queue) in `from-internal`:

```bash
curl -sS -u "$ARI_AUTH" -X POST \
  -H "Content-Type: application/json" \
  "$ARI_URL/channels" \
  -d '{
    "endpoint": "PJSIP/1001",
    "extension": "1002",
    "context": "from-internal",
    "priority": 1,
    "callerId": "\"Agent 1001\" <1001>",
    "timeout": 30
  }'
```

### List active channels

```bash
curl -sS -u "$ARI_AUTH" "$ARI_URL/channels"
```

### Hang up an active channel

```bash
curl -sS -u "$ARI_AUTH" -X DELETE "$ARI_URL/channels/<channelId>"
```

### Send a SIP MESSAGE to an extension

```bash
curl -sS -u "$ARI_AUTH" -X PUT \
  -H "Content-Type: application/json" \
  "$ARI_URL/endpoints/PJSIP/1001/sendMessage" \
  -d '{
    "from": "sip:system@asterisk",
    "body": "You have a new ticket assigned."
  }'
```

---

## 5. Real-Time Events (WebSocket)

Subscribe to Asterisk events over WebSocket to push live extension online/offline and call state updates to your external app without polling.

```bash
# Using websocat (or wscat)
websocat "ws://127.0.0.1:8088/ari/events?api_key=${ARI_AUTH}&app=ext-monitor&subscribeAll=true"
```

For WSS over port `8089` (with self-signed cert in local dev):

```bash
websocat -k "wss://${HOST_IP}:8089/ari/events?api_key=${ARI_AUTH}&app=ext-monitor&subscribeAll=true"
```

### Key events to handle

| Event `type` | When it fires | Useful fields |
|---|---|---|
| `ContactStatusChange` | SIP client registers, unregisters, or becomes reachable/unreachable | `endpoint.resource`, `contact_info.contact_status`, `contact_info.uri` |
| `EndpointStateChange` | Endpoint transitions between `online` and `offline` | `endpoint.resource`, `endpoint.state` |
| `PeerStatusChange` | Peer registration status changes | `endpoint.resource`, `peer.peer_status` |
| `ChannelCreated` / `ChannelStateChange` | Call starts ringing (`Ringing`) or is answered (`Up`) | `channel.id`, `channel.name`, `channel.state`, `channel.caller` |
| `ChannelDestroyed` | Call ends | `channel.id`, `cause`, `cause_txt` |

---

## 6. Troubleshooting

| Symptom | Cause / Fix |
|---|---|
| `401 Unauthorized` | Check `ARI_USER` and `ARI_PASSWORD` in `.env` and restart Asterisk. |
| `404 Not Found` on `GET /ari/endpoints/PJSIP` (`No Endpoints found - invalid tech PJSIP`) | Asterisk returns `404` instead of `[]` when `ps_endpoints` has 0 rows. Use `GET /ari/endpoints` (returns `200 []`) or treat `404` as an empty list. |
| `404 Not Found` on `/ari/asterisk/config/dynamic/...` | Verify `sorcery.conf` maps `endpoint`/`auth`/`aor` to `realtime` and ODBC is connected (`asterisk -rx "odbc show"`). |
| `400 Bad Request` on `PUT .../endpoint/{id}` | Create `aor` and `auth` first, or verify attribute names match `ps_endpoints` columns. |
| SIP client gets `401` on `REGISTER` | Ensure `md5_cred` was computed with the exact `username:realm:password` string (`realm` defaults to `asterisk`). |
| Updated extension loses NAT/WebRTC settings | ARI `PUT` replaces all fields; always send the full `fields` array. |
| Browser CORS error calling ARI directly | Set `ARI_ALLOWED_ORIGINS` in `.env` (e.g., `http://localhost:3000` or `*` for dev) and restart Asterisk. |
| TLS certificate error on port `8089` | Port `8089` uses a self-signed cert generated by `entrypoint.sh`; pass `-k` in `curl`/`websocat` during local dev. |
