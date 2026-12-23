#!/bin/sh
# End-to-end smoke test (no softphones needed). Run from project root.
set -u
DC="docker-compose"
ax() { $DC exec -T asterisk asterisk -rx "$1"; }
psqlq() { $DC exec -T postgres psql -U asterisk -d asterisk -c "$1"; }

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
