#!/bin/sh
# End-to-end smoke test (no softphones needed). Run from project root.
set -eu
if docker compose version >/dev/null 2>&1; then
  DC="docker compose"
else
  DC="docker-compose"
fi
ax() { $DC exec -T asterisk asterisk -rx "$1"; }
psqlq() { $DC exec -T postgres psql -U asterisk -d asterisk -c "$1"; }
psqlv() { $DC exec -T postgres psql -U asterisk -d asterisk -tAc "$1"; }

echo "### Verify PJSIP PostgreSQL ARA (dynamic extension CRUD, no reload)"
psqlv "SELECT upsert_extension('1099', 'testpass', 'Smoke WebRTC', TRUE);" >/dev/null
psqlv "SELECT upsert_extension('1098', 'testpass', 'Smoke SIP', FALSE);" >/dev/null

EP_WEBRTC=$(ax "pjsip show endpoint 1099")
echo "$EP_WEBRTC" | grep -q "media_encryption.*: dtls" || { echo "ERROR: 1099 not visible as WebRTC endpoint in Asterisk" >&2; exit 1; }
EP_SIP=$(ax "pjsip show endpoint 1098")
echo "$EP_SIP" | grep -q "media_encryption.*: no" || { echo "ERROR: 1098 not visible as standard SIP endpoint in Asterisk" >&2; exit 1; }
ax "pjsip show auth 1099" | grep -q "auth_type.*: md5" || { echo "ERROR: 1099 auth is not md5" >&2; exit 1; }
ax "pjsip show aor 1099" | grep -q "max_contacts.*: 1" || { echo "ERROR: 1099 AOR not visible in Asterisk" >&2; exit 1; }

PLAIN_CHECK=$(psqlv "SELECT count(*) FROM ps_auths WHERE id IN ('1099','1098') AND (auth_type != 'md5' OR password IS NOT NULL OR md5_cred IS NULL);")
if [ "$PLAIN_CHECK" != "0" ]; then
  echo "ERROR: expected MD5-only credentials in ps_auths" >&2
  exit 1
fi

psqlq "SELECT id, callerid, webrtc, codecs, auth_type, registered FROM v_extensions WHERE id IN ('1099','1098') ORDER BY id;"

psqlv "SELECT delete_extension('1099');" >/dev/null
psqlv "SELECT delete_extension('1098');" >/dev/null
if ax "pjsip show endpoint 1099" | grep -q "Endpoint:  1099"; then
  echo "ERROR: 1099 still visible in Asterisk after delete_extension" >&2
  exit 1
fi
echo "ARA PJSIP CRUD verified OK."

echo "### Build runtime-only test dialplan"
ax 'dialplan add extension 9999,1,Answer() into test-agent replace'
ax 'dialplan add extension 9999,2,Playback(hello-world) into test-agent replace'
ax 'dialplan add extension 9999,3,Wait(2) into test-agent replace'
ax 'dialplan add extension 9999,4,Hangup() into test-agent replace'
ax 'dialplan add extension login,1,Set(AGENT=1002) into test-agent replace'
ax 'dialplan add extension login,2,Gosub(sub-agent-toggle,s,1(sales)) into test-agent replace'
ax 'dialplan add extension login,3,Verbose(0,TOGGLE_TEST=${TOGGLE_RESULT}) into test-agent replace'
ax 'dialplan add extension login,4,Hangup() into test-agent replace'

echo "### Agent toggle test (1002 in sales): in -> out -> in"
for i in 1 2 3; do
  ax 'channel originate Local/login@test-agent application Wait 1' >/dev/null
  sleep 2
  ax 'queue show sales' | grep -E 'PJSIP/1002|No Members' || true
done

echo "### Add simulated auto-answer agent to support"
ax 'queue add member Local/9999@test-agent/n to support penalty 0 as SimAgent'
ax 'queue show support'

echo "### Caller presses 2 in IVR -> support queue"
ax 'channel originate Local/2@ivr-main application Playback demo-echotest' >/dev/null
sleep 14

echo "### IVR timeout path (no input, 3 tries)"
ax 'channel originate Local/s@ivr-main application Wait 30' >/dev/null
sleep 28

echo "### Cleanup"
ax 'queue remove member Local/9999@test-agent/n from support'
ax 'queue remove member PJSIP/1002 from sales'

echo "### CDR"
psqlq "SELECT id, calldate, src, dst, dcontext, disposition, billsec, userfield, recordingfile FROM cdr ORDER BY id DESC LIMIT 6;"
echo "### queue_log"
psqlq "SELECT id, time, callid, queuename, agent, event, data1, data2, data3 FROM queue_log ORDER BY id DESC LIMIT 15;"
echo "### Recordings"
find recordings -name '*.wav' -exec ls -la {} \;
echo "### Verify latest CDR recording is 2-channel stereo"
REC_REL=$($DC exec -T postgres psql -U asterisk -d asterisk -tAc "SELECT recordingfile FROM cdr WHERE recordingfile != '' ORDER BY id DESC LIMIT 1;")
if [ -z "$REC_REL" ]; then
  echo "ERROR: no recordingfile found in CDR" >&2
  exit 1
fi
LATEST="/var/spool/asterisk/monitor/${REC_REL}"
$DC exec -T asterisk soxi "$LATEST"
CH=$($DC exec -T asterisk soxi -c "$LATEST")
if [ "$CH" != "2" ]; then
  echo "ERROR: expected 2 channels (stereo), got: $CH" >&2
  exit 1
fi
