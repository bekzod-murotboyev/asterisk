-- =====================================================================
--  Asterisk 20 PJSIP Realtime Architecture (ARA) schema for PostgreSQL
--
--  Tables: ps_aors, ps_auths, ps_endpoints, ps_contacts
--  Helpers: upsert_extension(...), delete_extension(...), v_extensions
--
--  Idempotent: safe to re-run against an existing database.
-- =====================================================================

-- 1. Address of Record (AOR)
CREATE TABLE IF NOT EXISTS ps_aors (
    id                   VARCHAR(40)  PRIMARY KEY,
    contact              VARCHAR(255),
    default_expiration   INTEGER,
    mailboxes            VARCHAR(80),
    max_contacts         INTEGER      DEFAULT 1,
    minimum_expiration   INTEGER,
    remove_existing      VARCHAR(10)  DEFAULT 'yes',
    qualify_frequency    INTEGER      DEFAULT 30,
    authenticate_qualify VARCHAR(10),
    maximum_expiration   INTEGER,
    outbound_proxy       VARCHAR(255),
    support_path         VARCHAR(10),
    qualify_timeout      DOUBLE PRECISION DEFAULT 3.0,
    voicemail_extension  VARCHAR(40),
    remove_unavailable   VARCHAR(10)
);

-- 2. Authentication (MD5 digest by default; plaintext password left NULL)
CREATE TABLE IF NOT EXISTS ps_auths (
    id             VARCHAR(40)  PRIMARY KEY,
    auth_type      VARCHAR(20)  DEFAULT 'md5',
    nonce_lifetime INTEGER,
    md5_cred       VARCHAR(40),
    password       VARCHAR(80),
    realm          VARCHAR(40)  DEFAULT 'asterisk',
    username       VARCHAR(40),
    refresh_token  VARCHAR(255),
    oauth_clientid VARCHAR(255),
    oauth_secret   VARCHAR(255)
);

-- 3. PJSIP Endpoints (defaults tuned for Docker NAT + WebRTC)
CREATE TABLE IF NOT EXISTS ps_endpoints (
    id                     VARCHAR(40)  PRIMARY KEY,
    transport              VARCHAR(40),
    aors                   VARCHAR(200),
    auth                   VARCHAR(40),
    context                VARCHAR(40)  DEFAULT 'from-internal',
    disallow               VARCHAR(200) DEFAULT 'all',
    allow                  VARCHAR(200) DEFAULT 'opus,ulaw,alaw',
    direct_media           VARCHAR(10)  DEFAULT 'no',
    rtp_symmetric          VARCHAR(10)  DEFAULT 'yes',
    force_rport            VARCHAR(10)  DEFAULT 'yes',
    rewrite_contact        VARCHAR(10)  DEFAULT 'yes',
    dtmf_mode              VARCHAR(20)  DEFAULT 'rfc4733',
    language               VARCHAR(40)  DEFAULT 'en',
    device_state_busy_at   INTEGER      DEFAULT 1,
    webrtc                 VARCHAR(10)  DEFAULT 'yes',
    dtls_auto_generate_cert VARCHAR(10) DEFAULT 'yes',
    callerid               VARCHAR(80),
    mailboxes              VARCHAR(40),
    named_call_group       VARCHAR(40),
    named_pickup_group     VARCHAR(40),
    outbound_auth          VARCHAR(40),
    outbound_proxy         VARCHAR(255),
    ice_support            VARCHAR(10),
    media_encryption       VARCHAR(20),
    use_avpf               VARCHAR(10),
    rtcp_mux               VARCHAR(10),
    dtls_verify            VARCHAR(40),
    dtls_setup             VARCHAR(20),
    timers                 VARCHAR(20),
    moh_suggest            VARCHAR(40)
);

-- 4. Live SIP Contacts (written by Asterisk on REGISTER / removed on expiry)
CREATE TABLE IF NOT EXISTS ps_contacts (
    id                   VARCHAR(255) PRIMARY KEY,
    uri                  VARCHAR(511),
    expiration_time      BIGINT,
    qualify_frequency    INTEGER,
    outbound_proxy       VARCHAR(255),
    path                 TEXT,
    user_agent           VARCHAR(255),
    qualify_timeout      DOUBLE PRECISION,
    reg_server           VARCHAR(255),
    authenticate_qualify VARCHAR(10),
    via_addr             VARCHAR(40),
    via_port             INTEGER,
    call_id              VARCHAR(255),
    endpoint             VARCHAR(40),
    prune_on_boot        VARCHAR(10)
);

-- Ensure boolean-like columns can hold 'true'/'false' written by Asterisk Sorcery
DROP VIEW IF EXISTS v_extensions;
ALTER TABLE ps_aors      ALTER COLUMN remove_existing         TYPE VARCHAR(10),
                         ALTER COLUMN authenticate_qualify    TYPE VARCHAR(10),
                         ALTER COLUMN support_path            TYPE VARCHAR(10),
                         ALTER COLUMN remove_unavailable      TYPE VARCHAR(10);
ALTER TABLE ps_endpoints ALTER COLUMN direct_media            TYPE VARCHAR(10),
                         ALTER COLUMN rtp_symmetric           TYPE VARCHAR(10),
                         ALTER COLUMN force_rport             TYPE VARCHAR(10),
                         ALTER COLUMN rewrite_contact         TYPE VARCHAR(10),
                         ALTER COLUMN webrtc                  TYPE VARCHAR(10),
                         ALTER COLUMN dtls_auto_generate_cert TYPE VARCHAR(10),
                         ALTER COLUMN ice_support             TYPE VARCHAR(10),
                         ALTER COLUMN use_avpf                TYPE VARCHAR(10),
                         ALTER COLUMN rtcp_mux                TYPE VARCHAR(10);
ALTER TABLE ps_contacts  ALTER COLUMN authenticate_qualify    TYPE VARCHAR(10),
                         ALTER COLUMN prune_on_boot           TYPE VARCHAR(10);

CREATE INDEX IF NOT EXISTS ps_contacts_endpoint_idx
    ON ps_contacts (endpoint);
CREATE INDEX IF NOT EXISTS ps_contacts_qualifyfreq_exp_idx
    ON ps_contacts (qualify_frequency, expiration_time);

-- =====================================================================
--  Helper: create or update a PJSIP extension in one call
--
--  Examples:
--    SELECT upsert_extension('1001', 'secret123', 'Agent 1001');               -- WebRTC (default)
--    SELECT upsert_extension('1002', 'secret456', 'Desk Phone', FALSE);        -- Standard SIP (UDP/TCP)
--    SELECT upsert_extension('1003', NULL, 'Prehashed', TRUE, 1, 'asterisk', 'from-internal', '<md5>');
-- =====================================================================
CREATE OR REPLACE FUNCTION upsert_extension(
    p_id           TEXT,
    p_password     TEXT    DEFAULT NULL,
    p_callerid     TEXT    DEFAULT NULL,
    p_webrtc       BOOLEAN DEFAULT TRUE,
    p_max_contacts INTEGER DEFAULT 1,
    p_realm        TEXT    DEFAULT 'asterisk',
    p_context      TEXT    DEFAULT 'from-internal',
    p_md5_cred     TEXT    DEFAULT NULL
) RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_md5      TEXT;
    v_callerid TEXT;
    v_webrtc   TEXT;
    v_dtls     TEXT;
    v_allow    TEXT;
BEGIN
    IF p_id IS NULL OR btrim(p_id) = '' THEN
        RAISE EXCEPTION 'p_id must be a non-empty extension identifier';
    END IF;

    IF NULLIF(p_md5_cred, '') IS NOT NULL THEN
        v_md5 := lower(btrim(p_md5_cred));
    ELSIF NULLIF(p_password, '') IS NOT NULL THEN
        v_md5 := md5(p_id || ':' || p_realm || ':' || p_password);
    ELSE
        RAISE EXCEPTION 'Either p_password or p_md5_cred must be provided';
    END IF;

    IF p_callerid IS NULL OR btrim(p_callerid) = '' THEN
        v_callerid := format('"Extension %s" <%s>', p_id, p_id);
    ELSIF p_callerid LIKE '%<%>%' THEN
        v_callerid := p_callerid;
    ELSE
        v_callerid := format('"%s" <%s>', replace(btrim(p_callerid), '"', ''), p_id);
    END IF;

    IF p_webrtc THEN
        v_webrtc := 'yes';
        v_dtls   := 'yes';
        v_allow  := 'opus,ulaw,alaw';
    ELSE
        v_webrtc := 'no';
        v_dtls   := 'no';
        v_allow  := 'ulaw,alaw,gsm';
    END IF;

    INSERT INTO ps_aors (id, max_contacts, remove_existing, qualify_frequency, qualify_timeout)
    VALUES (p_id, p_max_contacts, 'yes', 30, 3.0)
    ON CONFLICT (id) DO UPDATE SET
        max_contacts      = EXCLUDED.max_contacts,
        remove_existing   = EXCLUDED.remove_existing,
        qualify_frequency = EXCLUDED.qualify_frequency,
        qualify_timeout   = EXCLUDED.qualify_timeout;

    INSERT INTO ps_auths (id, auth_type, username, realm, md5_cred, password)
    VALUES (p_id, 'md5', p_id, p_realm, v_md5, NULL)
    ON CONFLICT (id) DO UPDATE SET
        auth_type = EXCLUDED.auth_type,
        username  = EXCLUDED.username,
        realm     = EXCLUDED.realm,
        md5_cred  = EXCLUDED.md5_cred,
        password  = NULL;

    INSERT INTO ps_endpoints (
        id, aors, auth, context, disallow, allow,
        direct_media, rtp_symmetric, force_rport, rewrite_contact,
        dtmf_mode, language, device_state_busy_at,
        webrtc, dtls_auto_generate_cert, callerid
    )
    VALUES (
        p_id, p_id, p_id, p_context, 'all', v_allow,
        'no', 'yes', 'yes', 'yes',
        'rfc4733', 'en', 1,
        v_webrtc, v_dtls, v_callerid
    )
    ON CONFLICT (id) DO UPDATE SET
        aors                    = EXCLUDED.aors,
        auth                    = EXCLUDED.auth,
        context                 = EXCLUDED.context,
        disallow                = EXCLUDED.disallow,
        allow                   = EXCLUDED.allow,
        direct_media            = EXCLUDED.direct_media,
        rtp_symmetric           = EXCLUDED.rtp_symmetric,
        force_rport             = EXCLUDED.force_rport,
        rewrite_contact         = EXCLUDED.rewrite_contact,
        dtmf_mode               = EXCLUDED.dtmf_mode,
        language                = EXCLUDED.language,
        device_state_busy_at    = EXCLUDED.device_state_busy_at,
        webrtc                  = EXCLUDED.webrtc,
        dtls_auto_generate_cert = EXCLUDED.dtls_auto_generate_cert,
        callerid                = EXCLUDED.callerid;
END;
$$;

-- =====================================================================
--  Helper: delete a PJSIP extension and any active contacts
-- =====================================================================
CREATE OR REPLACE FUNCTION delete_extension(p_id TEXT) RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    DELETE FROM ps_contacts  WHERE endpoint = p_id;
    DELETE FROM ps_endpoints WHERE id = p_id;
    DELETE FROM ps_auths     WHERE id = p_id;
    DELETE FROM ps_aors      WHERE id = p_id;
END;
$$;

-- =====================================================================
--  Read-only status view for external apps (never exposes md5_cred/password)
-- =====================================================================
CREATE OR REPLACE VIEW v_extensions AS
SELECT
    e.id,
    e.callerid,
    e.context,
    (e.webrtc = 'yes')                                    AS webrtc,
    e.allow                                               AS codecs,
    a.max_contacts,
    au.auth_type,
    au.realm,
    COALESCE(c.contact_count, 0)                          AS contact_count,
    (COALESCE(c.contact_count, 0) > 0)                    AS registered,
    c.user_agent,
    c.via_addr,
    c.expiration_time
FROM ps_endpoints e
LEFT JOIN ps_aors  a  ON a.id  = e.aors
LEFT JOIN ps_auths au ON au.id = e.auth
LEFT JOIN LATERAL (
    SELECT
        count(*)::integer                                 AS contact_count,
        max(user_agent)                                   AS user_agent,
        max(via_addr)                                     AS via_addr,
        max(expiration_time)                              AS expiration_time
    FROM ps_contacts
    WHERE endpoint = e.id
      AND (expiration_time IS NULL OR expiration_time > EXTRACT(EPOCH FROM now())::bigint)
) c ON TRUE;
