-- Call Detail Records (written by cdr_adaptive_odbc)
CREATE TABLE IF NOT EXISTS cdr (
    id            BIGSERIAL PRIMARY KEY,
    calldate      TIMESTAMP NOT NULL DEFAULT now(),
    clid          VARCHAR(255) NOT NULL DEFAULT '',
    src           VARCHAR(80)  NOT NULL DEFAULT '',
    dst           VARCHAR(80)  NOT NULL DEFAULT '',
    dcontext      VARCHAR(80)  NOT NULL DEFAULT '',
    channel       VARCHAR(255) NOT NULL DEFAULT '',
    dstchannel    VARCHAR(255) NOT NULL DEFAULT '',
    lastapp       VARCHAR(80)  NOT NULL DEFAULT '',
    lastdata      VARCHAR(512) NOT NULL DEFAULT '',
    duration      INTEGER      NOT NULL DEFAULT 0,
    billsec       INTEGER      NOT NULL DEFAULT 0,
    disposition   VARCHAR(45)  NOT NULL DEFAULT '',
    amaflags      VARCHAR(20)  NOT NULL DEFAULT '',
    accountcode   VARCHAR(80)  NOT NULL DEFAULT '',
    uniqueid      VARCHAR(150) NOT NULL DEFAULT '',
    linkedid      VARCHAR(150) NOT NULL DEFAULT '',
    peeraccount   VARCHAR(80)  NOT NULL DEFAULT '',
    sequence      INTEGER      NOT NULL DEFAULT 0,
    userfield     VARCHAR(255) NOT NULL DEFAULT '',
    recordingfile VARCHAR(255) NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS cdr_calldate_idx ON cdr (calldate);
CREATE INDEX IF NOT EXISTS cdr_src_idx      ON cdr (src);
CREATE INDEX IF NOT EXISTS cdr_dst_idx      ON cdr (dst);
CREATE INDEX IF NOT EXISTS cdr_uniqueid_idx ON cdr (uniqueid);
CREATE INDEX IF NOT EXISTS cdr_linkedid_idx ON cdr (linkedid);

-- Queue events (written by Asterisk realtime queue_log via ODBC)
CREATE TABLE IF NOT EXISTS queue_log (
    id        BIGSERIAL PRIMARY KEY,
    time      TIMESTAMP,
    callid    VARCHAR(80)  NOT NULL DEFAULT '',
    queuename VARCHAR(256) NOT NULL DEFAULT '',
    agent     VARCHAR(80)  NOT NULL DEFAULT '',
    event     VARCHAR(32)  NOT NULL DEFAULT '',
    data      VARCHAR(255) NOT NULL DEFAULT '',
    data1     VARCHAR(100) NOT NULL DEFAULT '',
    data2     VARCHAR(100) NOT NULL DEFAULT '',
    data3     VARCHAR(100) NOT NULL DEFAULT '',
    data4     VARCHAR(100) NOT NULL DEFAULT '',
    data5     VARCHAR(100) NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS queue_log_time_idx      ON queue_log (time);
CREATE INDEX IF NOT EXISTS queue_log_queuename_idx ON queue_log (queuename);
CREATE INDEX IF NOT EXISTS queue_log_callid_idx    ON queue_log (callid);
CREATE INDEX IF NOT EXISTS queue_log_event_idx     ON queue_log (event);

-- Handy reporting view: per-queue daily stats
CREATE OR REPLACE VIEW queue_daily_stats AS
SELECT date_trunc('day', time)::date AS day,
       queuename,
       count(*) FILTER (WHERE event = 'ENTERQUEUE')                          AS offered,
       count(*) FILTER (WHERE event = 'CONNECT')                             AS answered,
       count(*) FILTER (WHERE event = 'ABANDON')                             AS abandoned,
       round(avg(NULLIF(data1, '')::numeric) FILTER (WHERE event = 'CONNECT'), 1) AS avg_wait_sec
FROM queue_log
WHERE queuename NOT IN ('NONE', '')
GROUP BY 1, 2;
